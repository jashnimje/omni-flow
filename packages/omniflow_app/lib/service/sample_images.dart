import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'app_update.dart';

/// The ready-built images of the sample programs, one per sample and
/// board. The release builds them from the same sources the app shows, so
/// a sample can be flashed from a phone that cannot compile.
abstract interface class SampleImages {
  /// The image of [name] (`blink/esp32.bin`), checked against the
  /// checksum the release built it with. Downloads the release's images
  /// the first time. Throws [UpdateFailure] with words for the person.
  Future<Uint8List> image(String name, {void Function(double)? onProgress});
}

/// For tests and builds with no network: every image is missing.
class NoSampleImages implements SampleImages {
  const NoSampleImages();

  @override
  Future<Uint8List> image(String name, {void Function(double)? onProgress}) =>
      throw const UpdateFailure('The sample programs are not available here');
}

/// The release download with every sample image, and its manifest.
final _bundleName = RegExp(r'^omniflow-.+-samples\.tar\.gz$');
const manifestName = 'samples.json';

/// Downloads the newest release's `omniflow-<v>-samples.tar.gz` once,
/// checks it against the release's SHA256SUMS, unpacks it into [cache],
/// and checks each image against `samples.json` again before it is used.
class ReleaseSampleImages implements SampleImages {
  ReleaseSampleImages(
    this.cache, {
    this.fetchRelease = fetchLatestRelease,
    this.open = githubDownload,
  });

  final Directory cache;
  final FetchLatestRelease fetchRelease;
  final OpenDownload open;

  @override
  Future<Uint8List> image(
    String name, {
    void Function(double)? onProgress,
  }) async {
    var manifest = await _manifest();
    if (manifest == null || !manifest.containsKey(name)) {
      await _download(onProgress);
      manifest = await _manifest();
    }
    final entry = manifest?[name];
    if (entry == null) {
      throw const UpdateFailure(
        'The newest release has no ready-built copy of this sample for '
        'that board',
      );
    }
    final file = File('${cache.path}/$name');
    if (!await file.exists()) {
      throw const UpdateFailure('The downloaded samples are missing a file');
    }
    final bytes = await file.readAsBytes();
    if (sha256.convert(bytes).toString() != entry) {
      await file.delete();
      throw const UpdateFailure(
        'The ready-built sample did not match its checksum, so it was '
        'deleted. Try again to download it fresh',
      );
    }
    return bytes;
  }

  /// Image name to sha256, from the unpacked `samples.json`.
  Future<Map<String, String>?> _manifest() async {
    final file = File('${cache.path}/$manifestName');
    if (!await file.exists()) return null;
    try {
      final json = jsonDecode(await file.readAsString()) as Map;
      return {
        for (final MapEntry(:key, :value) in (json['images'] as Map).entries)
          '$key': '${(value as Map)['sha256']}',
      };
    } on Object {
      return null;
    }
  }

  Future<void> _download(void Function(double)? onProgress) async {
    final release = await fetchRelease();
    if (release == null) {
      throw const UpdateFailure('OmniFlow has no release to download from yet');
    }
    Uri? asset;
    Uri? sums;
    String? assetName;
    int? size;
    for (final a in (release['assets'] as List? ?? const [])) {
      if (a is! Map || a['name'] is! String) continue;
      final url = Uri.tryParse('${a['browser_download_url']}');
      if (_bundleName.hasMatch(a['name'] as String)) {
        (asset, assetName) = (url, a['name'] as String);
        size = a['size'] as int?;
      } else if (a['name'] == 'SHA256SUMS') {
        sums = url;
      }
    }
    if (asset == null || assetName == null) {
      throw const UpdateFailure(
        'The newest release has no ready-built samples yet',
      );
    }
    if (sums == null) {
      throw const UpdateFailure(
        'The release has no checksums, so the samples cannot be checked',
      );
    }
    if (!isReleaseAssetUrl(asset) || !isReleaseAssetUrl(sums)) {
      throw const UpdateFailure(
        'The download is not from OmniFlow\'s releases, so it was refused',
      );
    }
    final expected = parseSha256Sums(
      await utf8.decodeStream(await open(sums)),
    )[assetName];
    if (expected == null) {
      throw const UpdateFailure('The checksums do not list the samples');
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in await open(asset)) {
      bytes.add(chunk);
      if (size != null && size > 0) onProgress?.call(bytes.length / size);
    }
    final archive = bytes.takeBytes();
    if (sha256.convert(archive).toString() != expected) {
      throw const UpdateFailure(
        'The samples download did not match its checksum, so it was not used',
      );
    }
    await cache.create(recursive: true);
    for (final entry in readTarGz(archive)) {
      final file = File('${cache.path}/${entry.name}');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(entry.bytes, flush: true);
    }
  }
}

/// The regular files of a gzipped tar, with paths that stay inside it.
List<({String name, Uint8List bytes})> readTarGz(List<int> gz) =>
    readTar(Uint8List.fromList(gzip.decode(gz)));

/// The regular files of a ustar archive. A path with `..` or a leading `/`
/// is refused, so nothing is written outside the folder it is unpacked in.
List<({String name, Uint8List bytes})> readTar(Uint8List tar) {
  final out = <({String name, Uint8List bytes})>[];
  var at = 0;
  String field(int start, int length) {
    final raw = tar.sublist(at + start, at + start + length);
    final end = raw.indexOf(0);
    return latin1.decode(end < 0 ? raw : raw.sublist(0, end)).trim();
  }

  while (at + 512 <= tar.length) {
    if (tar.sublist(at, at + 512).every((b) => b == 0)) break;
    var name = field(0, 100);
    final prefix = field(345, 155);
    if (prefix.isNotEmpty) name = '$prefix/$name';
    final size = int.parse(
      field(124, 12).isEmpty ? '0' : field(124, 12),
      radix: 8,
    );
    final type = tar[at + 156];
    at += 512;
    if (at + size > tar.length) throw const FormatException('cut-off tar');
    name = name.startsWith('./') ? name.substring(2) : name;
    if (type == 0x30 || type == 0) {
      if (name.startsWith('/') || name.split('/').contains('..')) {
        throw FormatException('unsafe path in tar: $name');
      }
      out.add((name: name, bytes: tar.sublist(at, at + size)));
    }
    at += (size + 511) & ~511;
  }
  return out;
}
