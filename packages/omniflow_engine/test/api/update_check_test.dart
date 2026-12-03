import 'dart:io';

import 'package:omniflow_engine/omniflow_engine.dart';
import 'package:omniflow_engine/src/api/update_check.dart';
import 'package:test/test.dart';

import '../devices/fake_mdns.dart';

const _download = 'https://github.com/jashnimje/omni-flow/releases/download';

Map<String, Object?> _asset(String name, {int size = 1000}) => {
  'name': name,
  'size': size,
  'browser_download_url': '$_download/v1/$name',
};

/// GitHub's latest-release JSON with made-up downloads, as the release
/// workflow writes it: the "Which file do I need?" table, then the line the
/// updater reads.
Map<String, Object?> _release({
  String body =
      '| Which file do I need? |\n'
      '<!-- omniflow-release: version=1.2.0 build=60 -->\n'
      '## What changed',
  String tag = 'v1.2.0-build.60',
  String name = 'OmniFlow 1.2.0',
  String page = 'https://github.com/jashnimje/omni-flow/releases/tag/v1.2.0',
  List<String> assets = const [
    'omniflow-1.2.0-android.apk',
    'omniflow-1.2.0-firmware.zip',
    'omniflow-1.2.0-macos.zip',
    'SHA256SUMS',
  ],
}) => {
  'tag_name': tag,
  'name': name,
  'html_url': page,
  'body': body,
  'assets': [for (final a in assets) _asset(a)],
};

void main() {
  group('reading a release', () {
    test('takes the version and build from the body line', () {
      final r = ReleaseInfo.fromGitHub(_release());
      expect((r.version, r.build, r.label), ('1.2.0', 60, '1.2.0 (build 60)'));
      expect(r.app?.name, 'omniflow-1.2.0-android.apk');
      expect(r.app?.size, 1000);
      expect(r.firmware?.name, 'omniflow-1.2.0-firmware.zip');
      expect(r.sums, Uri.parse('$_download/v1/SHA256SUMS'));
      expect(r.page.path, '/jashnimje/omni-flow/releases/tag/v1.2.0');
    });

    test('falls back to the tag and the release name', () {
      final r = ReleaseInfo.fromGitHub(
        _release(body: 'notes', tag: 'v1.3', name: 'OmniFlow (build 70)'),
      );
      expect((r.version, r.build), ('1.3', 70));
      final bare = ReleaseInfo.fromGitHub(
        _release(body: '', tag: 'v2.0.1', name: ''),
      );
      expect((bare.version, bare.build), ('2.0.1', null));
    });

    test('finds the older Android name, and nothing that is not one', () {
      final legacy = ReleaseInfo.fromGitHub(
        _release(assets: ['omniflow-1.0.0-android-arm64.apk']),
      );
      expect(legacy.app?.name, 'omniflow-1.0.0-android-arm64.apk');
      final other = ReleaseInfo.fromGitHub(
        _release(assets: ['other-1.0.0-android.apk', 'firmware.zip']),
      );
      expect((other.app, other.firmware, other.sums), (null, null, null));
    });

    test('keeps the release page only over https', () {
      final r = ReleaseInfo.fromGitHub(_release(page: 'http://example.com/x'));
      expect(r.page, releasesPage);
    });

    test('is newer by version, then by build when both are known', () {
      final r = ReleaseInfo.fromGitHub(_release());
      expect(r.isNewerThan('1.1.9', 99), isTrue);
      expect(r.isNewerThan('1.2.0', 45), isTrue);
      expect(r.isNewerThan('1.2.0', 60), isFalse);
      expect(r.isNewerThan('1.2.0', 0), isFalse, reason: 'a local build');
      expect(r.isNewerThan('1.10.0', 1), isFalse);
      expect(compareVersions('1.10.0', '1.9.0'), 1);
      expect(compareVersions('1.2', '1.2.0'), 0);
    });
  });

  group('update.check', () {
    late Directory home;
    late OmniEngine engine;
    late Future<Map<String, Object?>?> Function() fetch;

    setUp(() async {
      home = await Directory.systemTemp.createTemp('omni_update');
      fetch = () async => _release();
      engine = await OmniEngine.open(
        home: home,
        secrets: InMemorySecretStore(),
        mdns: MdnsDiscovery(client: () => FakeMdns(const [])),
        latestRelease: () => fetch(),
      );
    });

    tearDown(() async {
      await engine.close();
      await home.delete(recursive: true);
    });

    test('compares against this engine by default', () async {
      final r = await engine.handle('update.check', const {});
      expect(r['ok'], isTrue, reason: '$r');
      expect(r['target'], 'app');
      expect((r['current'] as Map)['version'], omniflowEngineVersion);
      expect((r['current'] as Map)['build'], omniflowBuild);
      final latest = r['latest'] as Map;
      expect(latest['label'], '1.2.0 (build 60)');
      expect(latest['asset'], {
        'name': 'omniflow-1.2.0-android.apk',
        'url': '$_download/v1/omniflow-1.2.0-android.apk',
        'size': 1000,
      });
      expect(latest['sums'], '$_download/v1/SHA256SUMS');
    });

    test('gives the firmware download, against a version passed in', () async {
      final r = await engine.handle('update.check', const {
        'target': 'firmware',
        'version': '1.2.0',
        'build': 45,
      });
      expect(r['target'], 'firmware');
      expect(
        ((r['latest'] as Map)['asset'] as Map)['name'],
        'omniflow-1.2.0-firmware.zip',
      );
      expect(r['newer'], isTrue);
      final same = await engine.handle('update.check', const {
        'version': '1.2.0',
        'build': 60,
      });
      expect(same['newer'], isFalse);
    });

    test('a release without the download leaves it out', () async {
      fetch = () async => _release(assets: const ['SHA256SUMS']);
      final r = await engine.handle('update.check', const {
        'target': 'firmware',
      });
      expect((r['latest'] as Map).containsKey('asset'), isFalse);
    });

    test('no release yet is no error', () async {
      fetch = () async => null;
      final r = await engine.handle('update.check', const {});
      expect((r['ok'], r['latest'], r['newer']), (true, null, false));
    });

    test(
      'a failed fetch comes back in words, and a bad target is refused',
      () async {
        fetch = () async => throw ApiError(
          'unavailable',
          'GitHub is limiting checks right now. Try again in an hour',
        );
        final r = await engine.handle('update.check', const {});
        expect(r['ok'], isFalse);
        expect(
          (r['error'] as Map)['message'],
          'GitHub is limiting checks right now. Try again in an hour',
        );
        final bad = await engine.handle('update.check', const {'target': 'tv'});
        expect((bad['error'] as Map)['type'], 'invalid');
      },
    );

    test('agents may check, since it only reads public releases', () {
      expect(agentReadCommands, contains('update.check'));
      expect(agentRefusal('update.check', const {}, AgentAccess.read), isNull);
    });
  });

  test('downloads come only from this repository over https', () {
    expect(isReleaseAssetUrl(Uri.parse('$_download/v1/SHA256SUMS')), isTrue);
    expect(
      isReleaseAssetUrl(
        Uri.parse('https://github.com/someone/else/releases/download/v1/x'),
      ),
      isFalse,
    );
    expect(
      isUpdateHost(Uri.parse('https://objects.githubusercontent.com/')),
      isTrue,
    );
    expect(isUpdateHost(Uri.parse('http://github.com/')), isFalse);
  });
}
