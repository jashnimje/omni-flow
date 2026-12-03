// Checks the sample sketch library in assets/samples/ and builds every
// sketch with arduino-cli for every board it lists.
//
//   dart run tool/samples.dart check
//   dart run tool/samples.dart compile [--only id] [--board key] [--out DIR]
//       [--install-libs]
//
// check validates index.json. compile builds each (sample, board) pair one
// after another and keeps going after a failure. --install-libs first
// installs the exact library versions the index pins. --out DIR copies each
// image to DIR/<id>/<board>.<ext> and writes DIR/samples.json with their
// sizes and hashes, for the release.
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// arduino-cli's board id, the image it builds (after the sketch name) and
/// the extension the release gives it.
const _boards = {
  'esp32': ('esp32:esp32:esp32', '.ino.merged.bin', 'bin'),
  'esp8266': ('esp8266:esp8266:nodemcuv2', '.ino.bin', 'bin'),
  'pico_w': ('rp2040:rp2040:rpipicow', '.ino.uf2', 'uf2'),
  'uno': ('arduino:avr:uno', '.ino.hex', 'hex'),
};

/// The GPIOs on each board's headers, as in lib/ui/boards/board_maps.dart
/// (picoW, esp32DevKitC, nodeMcu, arduinoUno). Wiring may only use these.
final _headerGpios = <String, Set<int>>{
  'esp32': {
    ...[36, 39, 34, 35, 32, 33, 25, 26, 27, 14, 12, 13, 9, 10, 11],
    ...[23, 22, 1, 3, 21, 19, 18, 5, 17, 16, 4, 0, 2, 15, 8, 7, 6],
  },
  'esp8266': {17, 10, 9, 8, 11, 7, 6, 16, 5, 4, 0, 2, 14, 12, 13, 15, 3, 1},
  'pico_w': {for (var i = 0; i <= 22; i++) i, 26, 27, 28},
  'uno': {for (var i = 0; i <= 19; i++) i},
};

const _powerEnds = {'gnd', '3v3', '5v'};

const _categories = {
  'Basics',
  'Sensors',
  'Outputs',
  'Displays',
  'Wireless',
  'Power',
};

/// The library the research settled on, in order.
const _expectedIds = [
  'blink',
  'button_debounce',
  'pir_motion',
  'reed_switch',
  'dht22',
  'bme280',
  'ds18b20',
  'relay',
  'ir_send',
  'ir_receive',
  'rf433',
  'oled_ssd1306',
  'lcd_i2c',
  'neopixel',
  'servo_sweep',
  'ultrasonic',
  'ldr_light',
  'soil_moisture',
  'gas_sensor',
  'rotary_encoder',
  'buzzer_melody',
  'wifi_portal',
  'mqtt',
  'http_server',
  'ota_update',
  'deep_sleep',
  'ble_beacon',
  'nfc_rc522',
  'sim800l_sms',
  'ld2410_presence',
];

final _app = File(Platform.script.toFilePath()).parent.parent;
final _samplesDir = Directory('${_app.path}/assets/samples');

Future<void> main(List<String> args) async {
  if (args.isEmpty) _usage();
  switch (args.first) {
    case 'check':
      final (_, problems) = _load();
      if (problems.isNotEmpty) _fail(problems);
      stdout.writeln('index.json is valid: ${_expectedIds.length} samples');
    case 'compile':
      await _compile(args.skip(1).toList());
    default:
      _usage();
  }
}

Never _usage() {
  stderr.writeln(
    'usage: dart run tool/samples.dart check\n'
    '       dart run tool/samples.dart compile [--only id] [--board key] '
    '[--out DIR] [--install-libs]',
  );
  exit(64);
}

Never _fail(List<String> problems) {
  stderr.writeln('index.json has ${problems.length} problem(s):');
  for (final p in problems) {
    stderr.writeln('  $p');
  }
  exit(1);
}

/// Reads index.json and returns its samples with every problem found.
(List<Map<String, Object?>>, List<String>) _load() {
  final problems = <String>[];
  final file = File('${_samplesDir.path}/index.json');
  if (!file.existsSync()) return (const [], ['${file.path} is missing']);
  final Object? root;
  try {
    root = jsonDecode(file.readAsStringSync());
  } on FormatException catch (e) {
    return (const [], ['index.json is not JSON: ${e.message}']);
  }
  if (root is! Map || root['version'] != 1 || root['samples'] is! List) {
    return (const [], ['index.json needs {"version": 1, "samples": [...]}']);
  }
  final samples = <Map<String, Object?>>[];
  final ids = <String>{};
  for (final (i, raw) in (root['samples'] as List).indexed) {
    if (raw is! Map<String, Object?>) {
      problems.add('sample $i is not an object');
      continue;
    }
    final id = raw['id'];
    final where = id is String && id.isNotEmpty ? id : 'sample $i';
    if (id is! String || !RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(id)) {
      problems.add('$where: id must be snake_case');
    } else if (!ids.add(id)) {
      problems.add('$where: id is used twice');
    }
    problems.addAll(_checkSample(where, raw));
    samples.add(raw);
  }
  for (final id in _expectedIds) {
    if (!ids.contains(id)) problems.add('$id: sample is missing');
  }
  for (final id in ids.difference(_expectedIds.toSet())) {
    problems.add('$id: not one of the ${_expectedIds.length} samples');
  }
  return (samples, problems);
}

List<String> _checkSample(String id, Map<String, Object?> s) {
  final problems = <String>[];
  void need(bool ok, String what) {
    if (!ok) problems.add('$id: $what');
  }

  bool text(Object? v) => v is String && v.trim().isNotEmpty;
  for (final key in ['title', 'summary', 'about', 'category', 'file']) {
    need(text(s[key]), '$key must be a non-empty string');
  }
  need(
    _categories.contains(s['category']),
    'category must be one of ${_categories.join(', ')}',
  );
  need(s['wifi'] is bool, 'wifi must be true or false');

  final boards = s['boards'];
  final boardSet = <String>{};
  if (boards is! List || boards.isEmpty) {
    problems.add('$id: boards must be a non-empty list');
  } else {
    for (final b in boards) {
      need(_boards.containsKey(b), 'board "$b" is not one of ${_boards.keys}');
      need(boardSet.add('$b'), 'board "$b" is listed twice');
    }
  }
  need(
    !(s['wifi'] == true && boardSet.contains('uno')),
    'a Wi-Fi sample cannot list the uno',
  );

  final parts = s['parts'];
  need(
    parts is List && parts.every(text),
    'parts must be a list of non-empty strings',
  );

  final libraries = s['libraries'];
  if (libraries is! List) {
    problems.add('$id: libraries must be a list');
  } else {
    for (final lib in libraries) {
      if (lib is! Map || !text(lib['name']) || !text(lib['version'])) {
        problems.add('$id: each library needs a name and a version');
        continue;
      }
      final only = lib['boards'];
      need(
        only == null ||
            only is List && only.isNotEmpty && only.every(boardSet.contains),
        'library ${lib['name']} lists boards the sample does not',
      );
    }
  }

  final options = s['fqbnOptions'];
  need(
    options == null ||
        options is Map &&
            options.entries.every(
              (e) => boardSet.contains(e.key) && text(e.value),
            ),
    'fqbnOptions must map the sample\'s boards to option strings',
  );

  final file = s['file'];
  if (text(file)) {
    need(file == '$id/$id.ino', 'file must be $id/$id.ino');
    need(
      File('${_samplesDir.path}/$file').existsSync(),
      '$file does not exist',
    );
  }

  final wiring = s['wiring'];
  if (wiring is! Map<String, Object?>) {
    problems.add('$id: wiring must map each board to a list');
    return problems;
  }
  for (final b in boardSet) {
    need(wiring.containsKey(b), 'wiring has no list for $b');
  }
  var wires = 0;
  for (final MapEntry(key: board, value: list) in wiring.entries) {
    if (!boardSet.contains(board)) {
      problems.add('$id: wiring for $board, which is not in boards');
      continue;
    }
    if (list is! List) {
      problems.add('$id: wiring for $board must be a list');
      continue;
    }
    for (final wire in list) {
      wires++;
      if (wire is! Map || !text(wire['part'])) {
        problems.add('$id: a $board wire has no part');
        continue;
      }
      final to = wire['to'];
      final gpio = to is Map ? to['gpio'] : null;
      if (gpio is int) {
        need(
          _headerGpios[board]!.contains(gpio),
          '$board has no GPIO $gpio on its headers ("${wire['part']}")',
        );
      } else {
        need(
          _powerEnds.contains(to),
          '"${wire['part']}" on $board must go to {"gpio": n}, gnd, 3v3 or 5v',
        );
      }
    }
  }
  // A sample with parts has wires to show, and one with none has none.
  need(
    (parts is List && parts.isNotEmpty) == (wires > 0),
    'parts and wiring disagree: list both or neither',
  );
  return problems;
}

Future<void> _compile(List<String> args) async {
  String? only;
  String? board;
  String? out;
  var installLibs = false;
  final rest = args.iterator;
  String value() => rest.moveNext() ? rest.current : _usage();
  while (rest.moveNext()) {
    switch (rest.current) {
      case '--only':
        only = value();
      case '--board':
        board = value();
      case '--out':
        out = value();
      case '--install-libs':
        installLibs = true;
      default:
        _usage();
    }
  }
  if (board != null && !_boards.containsKey(board)) {
    stderr.writeln('--board must be one of ${_boards.keys.join(', ')}');
    exit(64);
  }

  final (samples, problems) = _load();
  if (problems.isNotEmpty) _fail(problems);
  if (only != null && !samples.any((s) => s['id'] == only)) {
    stderr.writeln('no sample called $only');
    exit(64);
  }

  if (installLibs && !await _installLibraries(samples)) exit(1);

  // Each pair keeps its own build folder between runs, so arduino-cli only
  // recompiles what changed and a re-run of one sample is quick.
  final cache = Directory('${Directory.systemTemp.path}/omniflow_samples_build')
    ..createSync(recursive: true);
  final work = Directory.systemTemp.createTempSync('omniflow_samples');
  final outDir = out == null ? null : Directory(out);
  outDir?.createSync(recursive: true);
  final images = _previousImages(outDir);

  var built = 0;
  final failed = <String>[];
  final started = DateTime.now();
  for (final s in samples) {
    final id = s['id'] as String;
    if (only != null && id != only) continue;
    final options = (s['fqbnOptions'] as Map?) ?? const {};
    // The ESP32 core copies its build output into a build/ folder beside
    // the sketch, so compile a copy and keep the assets folder clean.
    final sketch = Directory('${cache.path}/sketches/$id')
      ..createSync(recursive: true);
    File('${_samplesDir.path}/$id/$id.ino').copySync('${sketch.path}/$id.ino');
    for (final chip in (s['boards'] as List).cast<String>()) {
      if (board != null && chip != board) continue;
      final (baseFqbn, builtSuffix, ext) = _boards[chip]!;
      final option = options[chip];
      final fqbn = option == null ? baseFqbn : '$baseFqbn:$option';
      final output = '${work.path}/$id/$chip';
      final clock = Stopwatch()..start();
      final r = await Process.run('arduino-cli', [
        'compile',
        '--fqbn',
        fqbn,
        '--build-path',
        '${cache.path}/$id/$chip',
        '--output-dir',
        output,
        sketch.path,
      ]);
      final seconds = (clock.elapsedMilliseconds / 1000).toStringAsFixed(0);
      final image = File('$output/$id$builtSuffix');
      if (r.exitCode != 0 || !image.existsSync()) {
        failed.add('$id/$chip');
        stdout.writeln('FAILED  $id  $chip  (${seconds}s)');
        _showErrors('${r.stdout}\n${r.stderr}');
        continue;
      }
      var bytes = image.readAsBytesSync();
      if (chip == 'esp32') bytes = _trimmed(bytes);
      built++;
      stdout.writeln(
        'OK      $id  $chip  ${bytes.length} bytes  (${seconds}s)',
      );
      if (outDir != null) {
        final name = '$id/$chip.$ext';
        File('${outDir.path}/$name')
          ..parent.createSync(recursive: true)
          ..writeAsBytesSync(bytes);
        images[name] = {
          'bytes': bytes.length,
          'sha256': sha256.convert(bytes).toString(),
          'chip': chip,
        };
      }
    }
  }
  work.deleteSync(recursive: true);

  if (outDir != null) {
    final sorted = Map.fromEntries(
      images.entries.toList()..sort((a, b) => a.key.compareTo(b.key)),
    );
    File('${outDir.path}/samples.json').writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert({
        'built': DateTime.now().toUtc().toIso8601String(),
        'images': sorted,
      }),
    );
  }

  final minutes = DateTime.now().difference(started).inSeconds / 60;
  stdout.writeln(
    '$built built, ${failed.length} failed '
    'in ${minutes.toStringAsFixed(1)} min',
  );
  if (failed.isNotEmpty) {
    stdout.writeln('Failed: ${failed.join(', ')}');
    exit(1);
  }
}

/// Installs every library the index pins, at exactly that version. The
/// index lists each library's own dependencies too, so --no-deps keeps
/// arduino-cli from pulling in a newer version of one of them.
Future<bool> _installLibraries(List<Map<String, Object?>> samples) async {
  final wanted = <String>{
    for (final s in samples)
      for (final lib in (s['libraries'] as List).cast<Map>())
        '${lib['name']}@${lib['version']}',
  };
  var ok = true;
  for (final lib in wanted.toList()..sort()) {
    final r = await Process.run('arduino-cli', [
      'lib',
      'install',
      '--no-deps',
      lib,
    ]);
    if (r.exitCode == 0) {
      stdout.writeln('library $lib');
    } else {
      ok = false;
      stdout.writeln('library $lib FAILED');
      _showErrors('${r.stdout}\n${r.stderr}');
    }
  }
  return ok;
}

/// The images an earlier run already put in [out], so a run of one sample
/// keeps the others in samples.json.
Map<String, Object?> _previousImages(Directory? out) {
  if (out == null) return {};
  final file = File('${out.path}/samples.json');
  if (!file.existsSync()) return {};
  try {
    final images = (jsonDecode(file.readAsStringSync()) as Map)['images'];
    return {
      for (final MapEntry(:key, :value) in (images as Map).entries)
        if (File('${out.path}/$key').existsSync()) '$key': value,
    };
  } on Object {
    return {};
  }
}

/// The lines of a failed build worth reading: the errors, or the end.
void _showErrors(String log) {
  final lines = log.split('\n').where((l) => l.trim().isNotEmpty).toList();
  final errors = lines.where((l) => l.contains('error')).take(12).toList();
  for (final line
      in errors.isEmpty ? lines.skip(max(0, lines.length - 12)) : errors) {
    stdout.writeln('        $line');
  }
}

/// The merged ESP32 image is padded with 0xFF to the whole 4 MiB flash.
/// Writing the padding only erases what is blank already, so it stops at
/// the last 4 KiB sector that holds data. Same as tool/firmware_assets.dart.
Uint8List _trimmed(Uint8List image) {
  var end = image.length;
  while (end > 0 && image[end - 1] == 0xFF) {
    end--;
  }
  final sectors = (end + 0xFFF) & ~0xFFF;
  return Uint8List.sublistView(image, 0, sectors.clamp(0, image.length));
}
