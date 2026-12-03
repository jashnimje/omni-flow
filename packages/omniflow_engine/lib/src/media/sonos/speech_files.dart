import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

/// Turns words into a sound file a speaker can play. Null when the words
/// could not be spoken.
abstract interface class SpeechFiles {
  Future<File?> synthesize(String text);
}

/// The speech this machine has: `say` on macOS, `espeak-ng` on Linux, none
/// elsewhere (the Android app brings its own).
SpeechFiles? platformSpeechFiles() {
  if (Platform.isMacOS) return const CommandSpeechFiles.say();
  if (Platform.isLinux) return const CommandSpeechFiles.espeak();
  return null;
}

/// Speech from a local program. The words go in a file the program reads,
/// never on its command line, so no text can become an option.
class CommandSpeechFiles implements SpeechFiles {
  /// macOS `say`, 16-bit little-endian PCM at 22050 Hz.
  const CommandSpeechFiles.say() : _program = 'say', _args = _sayArgs;

  /// Linux `espeak-ng`.
  const CommandSpeechFiles.espeak()
    : _program = 'espeak-ng',
      _args = _espeakArgs;

  final String _program;
  final List<String> Function(String textFile, String wavFile) _args;

  static List<String> _sayArgs(String text, String wav) => [
    '-f',
    text,
    '-o',
    wav,
    '--data-format=LEI16@22050',
  ];

  static List<String> _espeakArgs(String text, String wav) => [
    '-f',
    text,
    '-w',
    wav,
  ];

  @override
  Future<File?> synthesize(String text) async {
    final dir = await Directory.systemTemp.createTemp('omniflow_speech');
    final words = File('${dir.path}/words.txt');
    final wav = File('${dir.path}/announcement.wav');
    try {
      await words.writeAsString(text);
      final result = await Process.run(
        _program,
        _args(words.path, wav.path),
      ).timeout(const Duration(seconds: 30));
      await words.delete();
      if (result.exitCode != 0 || !await wav.exists()) {
        await dir.delete(recursive: true);
        return null;
      }
      return wav;
    } on ProcessException {
      await dir.delete(recursive: true);
      return null;
    } on TimeoutException {
      await dir.delete(recursive: true);
      return null;
    }
  }
}

/// How long a PCM WAV file plays, from its header, or null when it is not
/// one.
int? wavDurationMs(Uint8List bytes) {
  if (bytes.length < 44) return null;
  String tag(int at) => String.fromCharCodes(bytes.sublist(at, at + 4));
  if (tag(0) != 'RIFF' || tag(8) != 'WAVE') return null;
  final data = ByteData.sublistView(bytes);
  int? byteRate;
  var at = 12;
  while (at + 8 <= bytes.length) {
    final id = tag(at);
    final size = data.getUint32(at + 4, Endian.little);
    if (id == 'fmt ' && at + 16 <= bytes.length) {
      byteRate = data.getUint32(at + 16, Endian.little);
    } else if (id == 'data') {
      if (byteRate == null || byteRate == 0) return null;
      // A streamed WAV leaves the size at its maximum: use what is there.
      final length = size == 0xffffffff || at + 8 + size > bytes.length
          ? bytes.length - at - 8
          : size;
      return length * 1000 ~/ byteRate;
    }
    at += 8 + size + (size.isOdd ? 1 : 0);
  }
  return null;
}
