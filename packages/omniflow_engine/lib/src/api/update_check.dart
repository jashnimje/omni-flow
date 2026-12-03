import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'api_error.dart';
import 'command_args.dart';
import '../version.dart';

/// Where OmniFlow's releases are published. The repository is public, so a
/// check needs no sign in.
const updateRepo = 'jashnimje/omni-flow';
final latestReleaseApi = Uri.https(
  'api.github.com',
  '/repos/$updateRepo/releases/latest',
);
final releasesPage = Uri.https('github.com', '/$updateRepo/releases/latest');

/// The line the release workflow writes into every release body:
/// `<!-- omniflow-release: version=1.0.0 build=45 -->`.
final _releaseLine = RegExp(
  r'omniflow-release:\s*version=([0-9][0-9.]*)\s+build=(\d+)',
);
final _buildInName = RegExp(r'\(build (\d+)\)');
final _versionInTag = RegExp(r'^v?([0-9]+(?:\.[0-9]+)*)');

/// The Android download every release carries, `omniflow-<v>-android.apk`.
/// Releases before the downloads were sorted named it `-android-arm64.apk`.
final _apkName = RegExp(r'^omniflow-.+-android\.apk$');
final _legacyApkName = RegExp(r'^omniflow-.+-android-arm64\.apk$');

/// The board firmware, one folder per board, `omniflow-<v>-firmware.zip`.
final _firmwareName = RegExp(r'^omniflow-.+-firmware\.zip$');
const _sumsName = 'SHA256SUMS';

/// Hosts an update may come from: the release page and the two CDNs
/// GitHub redirects release downloads to.
const updateHosts = {
  'github.com',
  'objects.githubusercontent.com',
  'release-assets.githubusercontent.com',
};

/// A release download is only fetched from this repository's releases.
bool isReleaseAssetUrl(Uri url) =>
    url.scheme == 'https' &&
    url.host == 'github.com' &&
    url.path.startsWith('/$updateRepo/releases/download/');

/// A hop of a download (the asset url or a redirect) is followed only over
/// https to [updateHosts].
bool isUpdateHost(Uri url) =>
    url.scheme == 'https' && updateHosts.contains(url.host);

/// What an update is for: the app, or the board firmware.
enum UpdateTarget { app, firmware }

/// One download of a release.
typedef ReleaseAsset = ({String name, Uri? url, int? size});

/// The newest release, as far as a check needs it. It reads GitHub's
/// latest-release JSON by the rules the app's own updater uses.
class ReleaseInfo {
  const ReleaseInfo({
    required this.version,
    required this.build,
    required this.page,
    this.app,
    this.firmware,
    this.sums,
  });

  /// The version and build come from the release body's `omniflow-release`
  /// line, then from the release name and the tag.
  factory ReleaseInfo.fromGitHub(Map<String, Object?> json) {
    final body = json['body'] is String ? json['body']! as String : '';
    final name = json['name'] is String ? json['name']! as String : '';
    final tag = json['tag_name'] is String ? json['tag_name']! as String : '';
    final line = _releaseLine.firstMatch(body);
    final version =
        line?.group(1) ?? _versionInTag.firstMatch(tag)?.group(1) ?? '';
    final buildText = line?.group(2) ?? _buildInName.firstMatch(name)?.group(1);
    final page = Uri.tryParse(
      json['html_url'] is String ? json['html_url']! as String : '',
    );

    Map<String, Object?>? asset(bool Function(String) matches) {
      final assets = json['assets'];
      if (assets is! List) return null;
      for (final a in assets) {
        if (a is Map && a['name'] is String && matches(a['name'] as String)) {
          return Map<String, Object?>.from(a);
        }
      }
      return null;
    }

    ReleaseAsset? download(Map<String, Object?>? a) => a == null
        ? null
        : (
            name: a['name']! as String,
            url: a['browser_download_url'] is String
                ? Uri.tryParse(a['browser_download_url']! as String)
                : null,
            size: a['size'] is int ? a['size']! as int : null,
          );

    return ReleaseInfo(
      version: version,
      build: buildText == null ? null : int.tryParse(buildText),
      page: page != null && page.scheme == 'https' ? page : releasesPage,
      app: download(asset(_apkName.hasMatch) ?? asset(_legacyApkName.hasMatch)),
      firmware: download(asset(_firmwareName.hasMatch)),
      sums: download(asset((n) => n == _sumsName))?.url,
    );
  }

  final String version;

  /// Null for a release made before builds were numbered.
  final int? build;
  final Uri page;

  /// The Android app, the one download the app installs itself.
  final ReleaseAsset? app;
  final ReleaseAsset? firmware;

  /// The `SHA256SUMS` file that covers every download.
  final Uri? sums;

  /// `1.0.0 (build 45)`.
  String get label => build == null ? version : '$version (build $build)';

  ReleaseAsset? assetFor(UpdateTarget target) => switch (target) {
    UpdateTarget.app => app,
    UpdateTarget.firmware => firmware,
  };

  /// Whether this release is newer than [version] and [build]: a higher
  /// version, or the same version with a higher build. Without both builds
  /// only the versions count, and build 0 is a local build.
  bool isNewerThan(String version, int build) {
    final byVersion = compareVersions(this.version, version);
    if (byVersion != 0) return byVersion > 0;
    final mine = this.build;
    return mine != null && build > 0 && mine > build;
  }
}

/// Compares dotted versions number by number, so 1.10.0 is after 1.9.0.
int compareVersions(String a, String b) {
  List<int> parts(String v) => [
    for (final p in v.split('.')) int.tryParse(p) ?? 0,
  ];
  final x = parts(a);
  final y = parts(b);
  for (var i = 0; i < x.length || i < y.length; i++) {
    final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (d != 0) return d.sign;
  }
  return 0;
}

/// Fetches the newest release's JSON, or null when the repository has none
/// published. Throws an [ApiError] in words for the person. Tests pass a
/// fixture instead.
typedef FetchLatestRelease = Future<Map<String, Object?>?> Function();

/// The newest release from GitHub's API. It gives up after 25 s, inside
/// the 30 s a hub client waits for a command that reaches the network.
Future<Map<String, Object?>?> fetchLatestRelease() async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final request = await client.getUrl(latestReleaseApi);
    request.headers
      ..set(HttpHeaders.acceptHeader, 'application/vnd.github+json')
      ..set(HttpHeaders.userAgentHeader, 'OmniFlow-engine');
    final response = await request.close().timeout(const Duration(seconds: 15));
    final text = await response
        .transform(utf8.decoder)
        .join()
        .timeout(const Duration(seconds: 15));
    if (response.statusCode == HttpStatus.notFound) return null;
    if (response.statusCode != HttpStatus.ok) {
      throw ApiError(
        'unavailable',
        response.statusCode == HttpStatus.forbidden ||
                response.statusCode == HttpStatus.tooManyRequests
            ? 'GitHub is limiting checks right now. Try again in an hour'
            : 'GitHub answered ${response.statusCode}. Try again later',
      );
    }
    final json = jsonDecode(text);
    if (json is! Map) {
      throw ApiError('unavailable', 'GitHub sent something odd');
    }
    return Map<String, Object?>.from(json);
  } on SocketException {
    throw ApiError('unreachable', 'No internet connection');
  } on TimeoutException {
    throw ApiError('timeout', 'GitHub did not answer in time');
  } on HandshakeException {
    throw ApiError('unreachable', 'The secure connection to GitHub failed');
  } on FormatException {
    throw ApiError('unavailable', 'GitHub sent something odd');
  } finally {
    client.close(force: true);
  }
}

/// `update.check {target?: app | firmware, version?, build?}`: whether a
/// newer release than [version] and [build] is out, and its download for
/// the target. They default to this engine's own, which the release built
/// from the same commit as the app and the firmware. Installing stays with
/// each platform: the app on Android, a flash for a board.
///
/// Returns `{target, current: {version, build, label}, latest: {version,
/// build, label, page, asset?: {name, url?, size?}, sums?} | null, newer}`.
/// `latest` is null when no release is out yet.
class UpdateCheck {
  UpdateCheck({FetchLatestRelease? fetch})
    : _fetch = fetch ?? fetchLatestRelease;

  final FetchLatestRelease _fetch;

  Map<String, CommandHandler> get commands => {'update.check': check};

  Future<Map<String, Object?>> check(Map<String, Object?> args) async {
    final name = optStringArg(args, 'target') ?? UpdateTarget.app.name;
    final target =
        UpdateTarget.values.asNameMap()[name] ??
        (throw ApiError('invalid', 'target is app or firmware'));
    final version = optStringArg(args, 'version') ?? omniflowEngineVersion;
    final build = optIntArg(args, 'build') ?? omniflowBuild;
    final current = {
      'version': version,
      'build': build,
      'label': build > 0 ? '$version (build $build)' : version,
    };
    final json = await _fetch();
    if (json == null) {
      return {
        'target': target.name,
        'current': current,
        'latest': null,
        'newer': false,
      };
    }
    final release = ReleaseInfo.fromGitHub(json);
    final asset = release.assetFor(target);
    return {
      'target': target.name,
      'current': current,
      'latest': {
        'version': release.version,
        'build': release.build,
        'label': release.label,
        'page': '${release.page}',
        if (asset != null)
          'asset': {
            'name': asset.name,
            'url': ?asset.url?.toString(),
            'size': ?asset.size,
          },
        'sums': ?release.sums?.toString(),
      },
      'newer': release.isNewerThan(version, build),
    };
  }
}
