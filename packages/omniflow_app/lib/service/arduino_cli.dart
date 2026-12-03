import 'dart:io';

/// arduino-cli on a computer, to build a sample from its source and write
/// it to the board in one step. Phones have none, so they flash the
/// release's ready-built image instead.
abstract interface class SketchBuilder {
  /// The path of arduino-cli, or null when it is not installed.
  Future<String?> find();

  /// Installs [libraries] (`Name@version`), builds [source] for [fqbn] and
  /// uploads it to [port]. Returns the last lines arduino-cli printed.
  /// Throws [SketchBuildFailure] when a step fails.
  Future<String> buildAndUpload({
    required String id,
    required String source,
    required String fqbn,
    required String port,
    required List<String> libraries,
  });
}

class SketchBuildFailure implements Exception {
  const SketchBuildFailure(this.message, this.output);

  final String message;

  /// What arduino-cli printed, for Developer details.
  final String output;

  @override
  String toString() => message;
}

/// The arduino-cli on this computer's PATH or in the usual install places.
class ArduinoCli implements SketchBuilder {
  ArduinoCli({this.run = Process.run});

  final Future<ProcessResult> Function(String, List<String>) run;
  String? _found;

  static List<String> get _places {
    final home = Platform.environment['HOME'] ?? '';
    return [
      '/opt/homebrew/bin/arduino-cli',
      '/usr/local/bin/arduino-cli',
      '/usr/bin/arduino-cli',
      '$home/bin/arduino-cli',
      '$home/.local/bin/arduino-cli',
    ];
  }

  @override
  Future<String?> find() async {
    if (_found != null) return _found;
    if (Platform.isAndroid || Platform.isIOS) return null;
    final paths = (Platform.environment['PATH'] ?? '')
        .split(Platform.isWindows ? ';' : ':')
        .where((p) => p.isNotEmpty);
    final exe = Platform.isWindows ? 'arduino-cli.exe' : 'arduino-cli';
    for (final path in [for (final p in paths) '$p/$exe', ..._places]) {
      if (await File(path).exists()) return _found = path;
    }
    return null;
  }

  @override
  Future<String> buildAndUpload({
    required String id,
    required String source,
    required String fqbn,
    required String port,
    required List<String> libraries,
  }) async {
    final cli = await find();
    if (cli == null) {
      throw const SketchBuildFailure('arduino-cli is not installed', '');
    }
    final dir = await Directory.systemTemp.createTemp('omniflow_sample');
    try {
      final sketch = Directory('${dir.path}/$id')..createSync();
      File('${sketch.path}/$id.ino').writeAsStringSync(source);
      if (libraries.isNotEmpty) {
        final libs = await run(cli, ['lib', 'install', ...libraries]);
        if (libs.exitCode != 0) {
          throw SketchBuildFailure(
            'arduino-cli could not install the libraries this sample needs',
            '${libs.stdout}\n${libs.stderr}',
          );
        }
      }
      final r = await run(cli, [
        'compile',
        '--upload',
        '--fqbn',
        fqbn,
        '--port',
        port,
        sketch.path,
      ]);
      final output = '${r.stdout}\n${r.stderr}'.trim();
      if (r.exitCode != 0) {
        throw SketchBuildFailure(
          output.contains('platform not installed') ||
                  output.contains('Platform') && output.contains('not found')
              ? 'arduino-cli does not have this board\'s core installed'
              : 'arduino-cli could not build or write the sample',
          output,
        );
      }
      final lines = output.split('\n');
      return lines.skip(lines.length > 6 ? lines.length - 6 : 0).join('\n');
    } finally {
      dir.deleteSync(recursive: true);
    }
  }
}

/// A computer with no arduino-cli, and every phone.
class NoSketchBuilder implements SketchBuilder {
  const NoSketchBuilder();

  @override
  Future<String?> find() async => null;

  @override
  Future<String> buildAndUpload({
    required String id,
    required String source,
    required String fqbn,
    required String port,
    required List<String> libraries,
  }) => throw const SketchBuildFailure('arduino-cli is not installed', '');
}
