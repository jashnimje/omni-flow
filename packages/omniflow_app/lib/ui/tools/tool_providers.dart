import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../service/arduino_cli.dart';
import '../../service/ble.dart';
import '../../service/sample_images.dart';
import '../../tools/samples/sample_index.dart';
import '../../tools/terminal/terminal_text.dart';

/// The BLE radio the scanner and the BLE terminal use. Tests stand in.
final bleRadioProvider = Provider<BleRadio>((ref) => const PluginBleRadio());

/// The release's ready-built sample images.
final sampleImagesProvider = Provider<SampleImages>(
  (ref) => _AppSampleImages(),
);

/// arduino-cli on a computer.
final sketchBuilderProvider = Provider<SketchBuilder>((ref) => ArduinoCli());

/// Where the sample sources and their index are read from.
final sampleBundleProvider = Provider<AssetBundle>((ref) => rootBundle);

/// Where a sample image is written before the engine flashes it. Tests
/// stand in.
final sampleTempDirProvider = Provider<Future<Directory> Function()>(
  (ref) => getTemporaryDirectory,
);

/// How this copy of the app flashes a sample.
enum FlashRoute {
  /// A phone: the release's image, over USB or the Pico's drive.
  phone,

  /// A computer: arduino-cli when it is installed, the image otherwise.
  computer,

  /// iOS: no USB serial at all.
  none,
}

final flashRouteProvider = Provider<FlashRoute>(
  (ref) => Platform.isAndroid
      ? FlashRoute.phone
      : Platform.isIOS
      ? FlashRoute.none
      : FlashRoute.computer,
);

/// The sample library, in its order.
final samplesProvider = FutureProvider<List<Sample>>((ref) async {
  final bundle = ref.read(sampleBundleProvider);
  return parseSampleIndex(await bundle.loadString('assets/samples/index.json'));
});

/// Opens the share sheet for some text, such as a terminal log or a
/// sketch. Tests stand in for it.
final shareTextProvider =
    Provider<Future<void> Function(String text, String subject)>(
      (ref) => (text, subject) async {
        await SharePlus.instance.share(
          ShareParams(text: text, subject: subject),
        );
      },
    );

/// The terminal's settings and saved commands, kept between visits.
final terminalPrefsStoreProvider = Provider<TerminalPrefsStore>(
  (ref) => FileTerminalPrefsStore(),
);

/// A command kept on the terminal for one tap.
typedef SavedCommand = ({String label, String text});

/// How the terminal reads and sends.
class TerminalPrefs {
  const TerminalPrefs({
    this.baud = 115200,
    this.ending = LineEnding.lf,
    this.hex = false,
    this.timestamps = true,
    this.saved = const [
      (label: 'Hello', text: 'hello'),
      (label: 'Status', text: 'status'),
    ],
  });

  final int baud;
  final LineEnding ending;
  final bool hex;
  final bool timestamps;
  final List<SavedCommand> saved;

  TerminalPrefs copyWith({
    int? baud,
    LineEnding? ending,
    bool? hex,
    bool? timestamps,
    List<SavedCommand>? saved,
  }) => TerminalPrefs(
    baud: baud ?? this.baud,
    ending: ending ?? this.ending,
    hex: hex ?? this.hex,
    timestamps: timestamps ?? this.timestamps,
    saved: saved ?? this.saved,
  );

  Map<String, Object?> toJson() => {
    'baud': baud,
    'ending': ending.name,
    'hex': hex,
    'timestamps': timestamps,
    'saved': [
      for (final s in saved) {'label': s.label, 'text': s.text},
    ],
  };

  static TerminalPrefs fromJson(Map<String, Object?> json) => TerminalPrefs(
    baud: json['baud'] as int? ?? 115200,
    ending:
        LineEnding.values.where((e) => e.name == json['ending']).firstOrNull ??
        LineEnding.lf,
    hex: json['hex'] == true,
    timestamps: json['timestamps'] != false,
    saved: [
      for (final s in (json['saved'] as List? ?? const []).cast<Map>())
        (label: '${s['label']}', text: '${s['text']}'),
    ],
  );
}

abstract interface class TerminalPrefsStore {
  Future<TerminalPrefs> load();

  Future<void> save(TerminalPrefs prefs);
}

class MemoryTerminalPrefsStore implements TerminalPrefsStore {
  MemoryTerminalPrefsStore([this.prefs = const TerminalPrefs()]);

  TerminalPrefs prefs;

  @override
  Future<TerminalPrefs> load() async => prefs;

  @override
  Future<void> save(TerminalPrefs prefs) async => this.prefs = prefs;
}

/// `terminal.json` in the app's own folder.
class FileTerminalPrefsStore implements TerminalPrefsStore {
  Future<File> _file() async =>
      File('${(await getApplicationSupportDirectory()).path}/terminal.json');

  @override
  Future<TerminalPrefs> load() async {
    try {
      final f = await _file();
      if (!await f.exists()) return const TerminalPrefs();
      return TerminalPrefs.fromJson(
        jsonDecode(await f.readAsString()) as Map<String, Object?>,
      );
    } on Object {
      return const TerminalPrefs();
    }
  }

  @override
  Future<void> save(TerminalPrefs prefs) async {
    final f = await _file();
    await f.parent.create(recursive: true);
    await f.writeAsString(jsonEncode(prefs.toJson()));
  }
}

/// The release images, kept in the app's own folder once downloaded.
class _AppSampleImages implements SampleImages {
  ReleaseSampleImages? _inner;

  @override
  Future<Uint8List> image(
    String name, {
    void Function(double)? onProgress,
  }) async {
    final inner = _inner ??= ReleaseSampleImages(
      Directory(
        '${(await getApplicationSupportDirectory()).path}/sample_images',
      ),
    );
    return inner.image(name, onProgress: onProgress);
  }
}
