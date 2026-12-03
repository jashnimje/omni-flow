import 'dart:convert';

/// The boards a sample is built for, with what each is called, the
/// arduino-cli board id and the image file the release builds.
const sampleBoards = {
  'esp32': (name: 'ESP32', fqbn: 'esp32:esp32:esp32', ext: 'bin'),
  'esp8266': (
    name: 'ESP8266 (NodeMCU)',
    fqbn: 'esp8266:esp8266:nodemcuv2',
    ext: 'bin',
  ),
  'pico_w': (name: 'Pico W', fqbn: 'rp2040:rp2040:rpipicow', ext: 'uf2'),
  'uno': (name: 'Arduino Uno', fqbn: 'arduino:avr:uno', ext: 'hex'),
};

/// Where one wire of a sample goes: a GPIO, or ground, 3.3 V or 5 V.
class SampleWire {
  const SampleWire(this.part, {this.gpio, this.power});

  /// The end on the part: "LED long leg, through the 220 ohm resistor".
  final String part;
  final int? gpio;

  /// `gnd`, `3v3` or `5v` when the wire goes to power.
  final String? power;
}

/// An Arduino library a sample needs, at the version it was built with.
class SampleLibrary {
  const SampleLibrary(this.name, this.version, {this.boards});

  final String name;
  final String version;

  /// The boards that use it, or null for all of the sample's boards.
  final List<String>? boards;

  bool usedOn(String board) => boards == null || boards!.contains(board);

  /// `Name@1.2.3`, as arduino-cli installs it.
  String get spec => '$name@$version';
}

/// One sample program: what it does, what it needs, how to wire it and
/// where its source is.
class Sample {
  const Sample({
    required this.id,
    required this.title,
    required this.summary,
    required this.about,
    required this.category,
    required this.parts,
    required this.libraries,
    required this.boards,
    required this.wiring,
    required this.file,
    this.wifi = false,
    this.fqbnOptions = const {},
  });

  final String id;
  final String title;
  final String summary;
  final String about;
  final String category;
  final List<String> parts;
  final List<SampleLibrary> libraries;
  final List<String> boards;
  final Map<String, List<SampleWire>> wiring;

  /// The source, under assets/samples/.
  final String file;
  final bool wifi;

  /// Options added to a board's arduino-cli id, such as the Bluetooth
  /// stack on a Pico W.
  final Map<String, String> fqbnOptions;

  String get asset => 'assets/samples/$file';

  /// The arduino-cli board id for [board], with this sample's options.
  String fqbn(String board) {
    final base = sampleBoards[board]!.fqbn;
    final option = fqbnOptions[board];
    return option == null ? base : '$base:$option';
  }

  /// The release image for [board]: `blink/esp32.bin`.
  String imageName(String board) => '$id/$board.${sampleBoards[board]!.ext}';

  List<SampleLibrary> librariesFor(String board) => [
    for (final l in libraries)
      if (l.usedOn(board)) l,
  ];

  /// Whether every word of [query] is in its title, summary, parts,
  /// libraries or category.
  bool matches(String query) {
    final words = query.toLowerCase().split(RegExp(r'\s+'))
      ..removeWhere((w) => w.isEmpty);
    if (words.isEmpty) return true;
    final text = [
      title,
      summary,
      category,
      id.replaceAll('_', ' '),
      ...parts,
      for (final l in libraries) l.name,
      for (final b in boards) sampleBoards[b]?.name ?? b,
      if (wifi) 'wifi wi-fi',
    ].join(' ').toLowerCase();
    return words.every(text.contains);
  }
}

/// The samples in an index.json, in its order.
List<Sample> parseSampleIndex(String text) {
  final json = jsonDecode(text) as Map<String, Object?>;
  return [
    for (final raw in (json['samples'] as List).cast<Map<String, Object?>>())
      Sample(
        id: raw['id'] as String,
        title: raw['title'] as String,
        summary: raw['summary'] as String,
        about: raw['about'] as String? ?? '',
        category: raw['category'] as String? ?? 'Basics',
        parts: [...(raw['parts'] as List? ?? const []).cast<String>()],
        libraries: [
          for (final l in (raw['libraries'] as List? ?? const []).cast<Map>())
            SampleLibrary(
              l['name'] as String,
              l['version'] as String,
              boards: (l['boards'] as List?)?.cast<String>(),
            ),
        ],
        boards: [...(raw['boards'] as List).cast<String>()],
        wiring: {
          for (final MapEntry(key: board, value: wires)
              in (raw['wiring'] as Map? ?? const {}).entries)
            '$board': [
              for (final w in (wires as List).cast<Map>())
                SampleWire(
                  w['part'] as String,
                  gpio: w['to'] is Map ? (w['to'] as Map)['gpio'] as int : null,
                  power: w['to'] is String ? w['to'] as String : null,
                ),
            ],
        },
        file: raw['file'] as String,
        wifi: raw['wifi'] == true,
        fqbnOptions: {
          for (final MapEntry(:key, :value)
              in (raw['fqbnOptions'] as Map? ?? const {}).entries)
            '$key': '$value',
        },
      ),
  ];
}

/// The categories in the order samples first use them.
List<String> sampleCategories(List<Sample> samples) =>
    {for (final s in samples) s.category}.toList();
