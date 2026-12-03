import 'dart:convert';
import 'dart:typed_data';

import '../../codecs/proto_wire.dart';

/// Message type ids and field numbers of the ESPHome native API, from
/// aioesphomeapi `api.proto` (each message's `option (id)`). Only what
/// OmniFlow reads or sends is here.
abstract final class EsphomeMsg {
  static const helloRequest = 1;
  static const helloResponse = 2;

  /// Named AuthenticationRequest in newer api.proto, same id and fields.
  static const connectRequest = 3;
  static const connectResponse = 4;
  static const disconnectRequest = 5;
  static const disconnectResponse = 6;
  static const pingRequest = 7;
  static const pingResponse = 8;
  static const deviceInfoRequest = 9;
  static const deviceInfoResponse = 10;
  static const listEntitiesRequest = 11;
  static const listBinarySensor = 12;
  static const listCover = 13;
  static const listFan = 14;
  static const listLight = 15;
  static const listSensor = 16;
  static const listSwitch = 17;
  static const listTextSensor = 18;
  static const listEntitiesDone = 19;
  static const subscribeStatesRequest = 20;
  static const binarySensorState = 21;
  static const coverState = 22;
  static const fanState = 23;
  static const lightState = 24;
  static const sensorState = 25;
  static const switchState = 26;
  static const textSensorState = 27;
  static const coverCommand = 30;
  static const fanCommand = 31;
  static const lightCommand = 32;
  static const switchCommand = 33;
  static const getTimeRequest = 36;
  static const getTimeResponse = 37;
  static const listNumber = 49;
  static const numberState = 50;
  static const numberCommand = 51;
  static const listSelect = 52;
  static const selectState = 53;
  static const selectCommand = 54;
  static const listButton = 61;
  static const buttonCommand = 62;

  /// The ListEntities replies OmniFlow turns into capabilities, by kind.
  static const listKinds = {
    listBinarySensor: EsphomeKind.binarySensor,
    listCover: EsphomeKind.cover,
    listFan: EsphomeKind.fan,
    listLight: EsphomeKind.light,
    listSensor: EsphomeKind.sensor,
    listSwitch: EsphomeKind.switch_,
    listTextSensor: EsphomeKind.textSensor,
    listNumber: EsphomeKind.number,
    listSelect: EsphomeKind.select,
    listButton: EsphomeKind.button,
  };
}

/// The API version OmniFlow says it speaks in its Hello (aioesphomeapi
/// sends 1.10).
const esphomeApiMajor = 1;
const esphomeApiMinor = 10;

enum EsphomeKind {
  binarySensor('binary_sensor'),
  cover('cover'),
  fan('fan'),
  light('light'),
  sensor('sensor'),
  switch_('switch'),
  textSensor('text_sensor'),
  number('number'),
  select('select'),
  button('button');

  const EsphomeKind(this.wireName);

  final String wireName;

  static EsphomeKind? fromWire(Object? name) =>
      values.where((k) => k.wireName == name).firstOrNull;
}

/// The light colour modes (api.proto `ColorMode`) are bit sets: these bits
/// say what a mode can do.
abstract final class EsphomeColorCapability {
  static const onOff = 1;
  static const brightness = 2;
  static const white = 4;
  static const colorTemperature = 8;
  static const rgb = 32;
}

/// One entity a device lists, kept in the device's `entities` setting so
/// its capabilities survive a restart without a connection.
class EsphomeEntity {
  const EsphomeEntity({
    required this.kind,
    required this.objectId,
    required this.key,
    required this.name,
    this.unit,
    this.min,
    this.max,
    this.step,
    this.options = const [],
    this.brightness = false,
    this.rgb = false,
    this.colorTemperature = false,
    this.minMireds,
    this.maxMireds,
    this.position = false,
  });

  final EsphomeKind kind;
  final String objectId;

  /// The fixed32 key every state and command names the entity by.
  final int key;
  final String name;
  final String? unit;

  /// A number's range and step.
  final double? min;
  final double? max;
  final double? step;

  /// A select's options.
  final List<String> options;

  /// What a light can do, from its colour modes.
  final bool brightness;
  final bool rgb;
  final bool colorTemperature;
  final double? minMireds;
  final double? maxMireds;

  /// A cover that takes a position.
  final bool position;

  /// Reads a ListEntities reply of [type], or null for one OmniFlow does
  /// not use.
  static EsphomeEntity? decode(int type, List<int> data) {
    final kind = EsphomeMsg.listKinds[type];
    if (kind == null) return null;
    final m = ProtoMessage.decode(data);
    final objectId = m.string(1);
    final key = m.integer(2);
    if (objectId == null || objectId.isEmpty || key == null) return null;
    final name = m.string(3) ?? objectId;
    switch (kind) {
      case EsphomeKind.sensor:
        return EsphomeEntity(
          kind: kind,
          objectId: objectId,
          key: key,
          name: name,
          unit: _nonEmpty(m.string(6)),
        );
      case EsphomeKind.number:
        return EsphomeEntity(
          kind: kind,
          objectId: objectId,
          key: key,
          name: name,
          min: m.float32(6),
          max: m.float32(7),
          step: m.float32(8),
          unit: _nonEmpty(m.string(11)),
        );
      case EsphomeKind.select:
        return EsphomeEntity(
          kind: kind,
          objectId: objectId,
          key: key,
          name: name,
          options: repeatedStrings(data, 6),
        );
      case EsphomeKind.light:
        final modes = m.integers(12);
        // Older firmware fills the legacy flags instead of colour modes.
        bool can(int bit, int legacyField) =>
            modes.any((mode) => mode & bit != 0) ||
            (modes.isEmpty && m.boolean(legacyField) == true);
        return EsphomeEntity(
          kind: kind,
          objectId: objectId,
          key: key,
          name: name,
          brightness: can(EsphomeColorCapability.brightness, 5),
          rgb: can(EsphomeColorCapability.rgb, 6),
          colorTemperature: can(EsphomeColorCapability.colorTemperature, 8),
          minMireds: m.float32(9),
          maxMireds: m.float32(10),
        );
      case EsphomeKind.cover:
        return EsphomeEntity(
          kind: kind,
          objectId: objectId,
          key: key,
          name: name,
          position: m.boolean(6) == true,
        );
      case _:
        return EsphomeEntity(
          kind: kind,
          objectId: objectId,
          key: key,
          name: name,
        );
    }
  }

  Map<String, Object?> toJson() => {
    'kind': kind.wireName,
    'objectId': objectId,
    'key': key,
    'name': name,
    'unit': ?unit,
    'min': ?min,
    'max': ?max,
    'step': ?step,
    if (options.isNotEmpty) 'options': options,
    if (brightness) 'brightness': true,
    if (rgb) 'rgb': true,
    if (colorTemperature) 'colorTemperature': true,
    'minMireds': ?minMireds,
    'maxMireds': ?maxMireds,
    if (position) 'position': true,
  };

  static EsphomeEntity? fromJson(Object? json) {
    if (json is! Map) return null;
    final kind = EsphomeKind.fromWire(json['kind']);
    final objectId = json['objectId'];
    final key = json['key'];
    if (kind == null || objectId is! String || key is! int) return null;
    double? d(String k) => (json[k] as num?)?.toDouble();
    return EsphomeEntity(
      kind: kind,
      objectId: objectId,
      key: key,
      name: json['name'] is String ? json['name'] as String : objectId,
      unit: json['unit'] as String?,
      min: d('min'),
      max: d('max'),
      step: d('step'),
      options: [
        for (final o in json['options'] as List? ?? const [])
          if (o is String) o,
      ],
      brightness: json['brightness'] == true,
      rgb: json['rgb'] == true,
      colorTemperature: json['colorTemperature'] == true,
      minMireds: d('minMireds'),
      maxMireds: d('maxMireds'),
      position: json['position'] == true,
    );
  }

  static String? _nonEmpty(String? s) => s == null || s.isEmpty ? null : s;
}

/// Every value of a repeated string [field] of the message in [data]:
/// [ProtoMessage] keeps only the last one of a string field.
List<String> repeatedStrings(List<int> data, int field) {
  final out = <String>[];
  var i = 0;
  while (i < data.length) {
    final key = readVarint(data, i);
    if (key == null) break;
    i += key.length;
    switch (key.value & 7) {
      case 0:
        final v = readVarint(data, i);
        if (v == null) return out;
        i += v.length;
      case 1:
        i += 8;
      case 5:
        i += 4;
      case 2:
        final n = readVarint(data, i);
        if (n == null || i + n.length + n.value > data.length) return out;
        i += n.length;
        if (key.value >> 3 == field) {
          out.add(
            utf8.decode(data.sublist(i, i + n.value), allowMalformed: true),
          );
        }
        i += n.value;
      default:
        return out;
    }
  }
  return out;
}

/// A state the device pushed, read into the value OmniFlow keeps for the
/// entity with [key]: a bool, a number, text, or for a light a map.
({int key, Object? value})? decodeEsphomeState(int type, List<int> data) {
  final m = ProtoMessage.decode(data);
  final key = m.integer(1);
  if (key == null) return null;
  bool missing(int field) => m.boolean(field) == true;
  switch (type) {
    case EsphomeMsg.binarySensorState:
      return (key: key, value: missing(3) ? null : m.boolean(2) ?? false);
    case EsphomeMsg.switchState:
      return (key: key, value: m.boolean(2) ?? false);
    case EsphomeMsg.sensorState:
      return (key: key, value: missing(3) ? null : _round(m.float32(2)));
    case EsphomeMsg.textSensorState:
      return (key: key, value: missing(3) ? null : m.string(2) ?? '');
    case EsphomeMsg.numberState:
      return (key: key, value: missing(3) ? null : _round(m.float32(2)));
    case EsphomeMsg.selectState:
      return (key: key, value: missing(3) ? null : m.string(2) ?? '');
    case EsphomeMsg.fanState:
      return (key: key, value: m.boolean(2) ?? false);
    case EsphomeMsg.coverState:
      // Position 0 is closed and 1 open, shown as a percentage.
      return (key: key, value: ((m.float32(3) ?? 0) * 100).round());
    case EsphomeMsg.lightState:
      return (
        key: key,
        value: {
          'state': m.boolean(2) ?? false,
          'brightness': ((m.float32(3) ?? 0) * 100).round(),
          'rgb': [
            for (final f in [4, 5, 6]) ((m.float32(f) ?? 0) * 255).round(),
          ],
          if (m.float32(8) case final mireds? when mireds > 0)
            'kelvin': (1000000 / mireds).round(),
        },
      );
  }
  return null;
}

/// A float32 sent as 21.399999618530273 shown as 21.4.
num? _round(double? v) {
  if (v == null || v.isNaN || v.isInfinite) return v;
  final r = double.parse(v.toStringAsFixed(4));
  return r == r.roundToDouble() ? r.toInt() : r;
}

/// The message to send for one command, as `(type, payload)`.
abstract final class EsphomeCommand {
  static (int, Uint8List) hello(String clientInfo) => (
    EsphomeMsg.helloRequest,
    (ProtoWriter()
          ..string(1, clientInfo)
          ..varint(2, esphomeApiMajor)
          ..varint(3, esphomeApiMinor))
        .toBytes(),
  );

  static (int, Uint8List) connect(String password) => (
    EsphomeMsg.connectRequest,
    (ProtoWriter()..string(1, password)).toBytes(),
  );

  static (int, Uint8List) empty(int type) => (type, Uint8List(0));

  static (int, Uint8List) getTime(DateTime now) => (
    EsphomeMsg.getTimeResponse,
    (ProtoWriter()..fixed32(1, now.millisecondsSinceEpoch ~/ 1000)).toBytes(),
  );

  static (int, Uint8List) switchState(int key, bool on) => (
    EsphomeMsg.switchCommand,
    (ProtoWriter()
          ..fixed32(1, key)
          ..boolean(2, on))
        .toBytes(),
  );

  static (int, Uint8List) button(int key) =>
      (EsphomeMsg.buttonCommand, (ProtoWriter()..fixed32(1, key)).toBytes());

  static (int, Uint8List) number(int key, double value) => (
    EsphomeMsg.numberCommand,
    (ProtoWriter()
          ..fixed32(1, key)
          ..float32(2, value))
        .toBytes(),
  );

  static (int, Uint8List) select(int key, String option) => (
    EsphomeMsg.selectCommand,
    (ProtoWriter()
          ..fixed32(1, key)
          ..string(2, option))
        .toBytes(),
  );

  static (int, Uint8List) fan(int key, bool on) => (
    EsphomeMsg.fanCommand,
    (ProtoWriter()
          ..fixed32(1, key)
          ..boolean(2, true)
          ..boolean(3, on))
        .toBytes(),
  );

  /// A cover moved to [position], 0 closed to 1 open.
  static (int, Uint8List) cover(int key, double position) => (
    EsphomeMsg.coverCommand,
    (ProtoWriter()
          ..fixed32(1, key)
          ..boolean(4, true)
          ..float32(5, position))
        .toBytes(),
  );

  /// LightCommandRequest: each part sent only with its `has_` flag.
  /// [brightness] is 0 to 1, [rgb] 0 to 1 each, [mireds] the white
  /// temperature.
  static (int, Uint8List) light(
    int key, {
    bool? state,
    double? brightness,
    (double, double, double)? rgb,
    double? mireds,
  }) {
    final w = ProtoWriter()..fixed32(1, key);
    if (state != null) {
      w
        ..boolean(2, true)
        ..boolean(3, state);
    }
    if (brightness != null) {
      w
        ..boolean(4, true)
        ..float32(5, brightness);
    }
    if (rgb != null) {
      w
        ..boolean(6, true)
        ..float32(7, rgb.$1)
        ..float32(8, rgb.$2)
        ..float32(9, rgb.$3);
    }
    if (mireds != null) {
      w
        ..boolean(12, true)
        ..float32(13, mireds);
    }
    return (EsphomeMsg.lightCommand, w.toBytes());
  }
}
