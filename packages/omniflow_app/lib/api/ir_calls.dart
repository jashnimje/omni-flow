import 'engine_calls.dart' show Json;

/// Every `ir.*` call the IR remote page and the add flow make, and the
/// `phone.ir` report the service sends once, with the fields read back
/// from their results. When the engine's shape changes, the change is
/// made here and nowhere else.
abstract final class IrCalls {
  static const status = 'ir.status';
  static const codesets = 'ir.codesets';
  static const remote = 'ir.remote';
  static const send = 'ir.send';
  static const ac = 'ir.ac';
  static const add = 'ir.add';
  static const phoneIr = 'phone.ir';

  /// The driver of an IR remote thing, so its page opens from the device
  /// list.
  static const driver = 'ir_remote';

  /// The sender that means this phone.
  static const phoneSender = 'phone';

  static Json kindArgs(String kind) => {'kind': kind};

  static Json idArgs(String id) => {'id': id};

  static Json keyArgs(String id, String key) => {'id': id, 'key': key};

  static Json digitsArgs(String id, String digits) => {
    'id': id,
    'digits': digits,
  };

  /// One key of a codeset, to test it before the remote is added.
  static Json testArgs(String sender, String codeset, String key) => {
    'sender': sender,
    'codeset': codeset,
    'key': key,
  };

  static Json acArgs(
    String id, {
    bool? power,
    String? mode,
    int? temperature,
    String? fan,
    bool? swing,
  }) => {
    'id': id,
    'power': ?power,
    'mode': ?mode,
    'temperature': ?temperature,
    'fan': ?fan,
    'swing': ?swing,
  };

  static Json addArgs(
    String codeset,
    String sender, {
    String? name,
    String? room,
  }) => {'codeset': codeset, 'sender': sender, 'name': ?name, 'room': ?room};

  /// What the phone reports about its IR blaster: `[[min, max], ...]` in
  /// Hz.
  static Json phoneIrArgs(bool hasEmitter, List<List<int>> frequencies) => {
    'hasEmitter': hasEmitter,
    'frequencies': frequencies,
  };

  static IrStatus statusOf(Json r) => IrStatus(r);

  static List<IrBrand> brandsOf(Json r) => [
    for (final b in r['brands'] as List? ?? const [])
      if (b is Map) IrBrand(Json.from(b)),
  ];

  static Map<String, IrCodesetView> codesetsOf(Json r) => {
    for (final c in r['codesets'] as List? ?? const [])
      if (c is Map) '${c['id']}': IrCodesetView(Json.from(c)),
  };

  static IrRemoteView remoteOf(Json r) => IrRemoteView(r);
}

/// `ir.status`: whether anything here can send infrared.
class IrStatus {
  const IrStatus(this.json);

  final Json json;

  /// True when this phone has an IR blaster or a board can send.
  bool get available => json['available'] == true;

  /// Null until the phone said.
  bool? get hasEmitter => json['hasEmitter'] as bool?;

  List<IrSenderView> get senders => [
    for (final s in json['senders'] as List? ?? const [])
      if (s is Map) IrSenderView(Json.from(s)),
  ];
}

class IrSenderView {
  const IrSenderView(this.json);

  final Json json;

  String get id => '${json['id']}';
  String get name => '${json['name'] ?? id}';
  bool get isPhone => json['kind'] == 'phone';
}

/// One brand of `ir.codesets`, with the codesets to try in order.
class IrBrand {
  const IrBrand(this.json);

  final Json json;

  String get kind => '${json['kind']}';
  String get brand => '${json['brand']}';
  List<String> get codesets => [
    for (final c in json['codesets'] as List? ?? const []) '$c',
  ];

  /// No codes in the library: the remote is learned with a board.
  bool get learnOnly => json['learn'] == true;
}

class IrCodesetView {
  const IrCodesetView(this.json);

  final Json json;

  String get id => '${json['id']}';
  String get name => '${json['name']}';
  List<String> get keys => [
    for (final k in json['keys'] as List? ?? const []) '$k',
  ];

  bool get isAc => json['ac'] is Map;

  /// The key the add flow tests: power on for an air conditioner, else
  /// power, or the first key it has.
  String? get testKey => isAc
      ? 'power_on'
      : keys.contains('power')
      ? 'power'
      : keys.contains('power_on')
      ? 'power_on'
      : keys.firstOrNull;
}

/// `ir.remote`: what an IR remote's page shows.
class IrRemoteView {
  const IrRemoteView(this.json);

  final Json json;

  String get id => '${json['id']}';
  String get name => '${json['name'] ?? id}';
  String? get senderProblem => json['senderProblem'] as String?;
  bool get digits => json['digits'] == true;

  Json get codeset => Json.from(json['codeset'] as Map? ?? const {});

  /// The keys it has, by key id, with their labels.
  Map<String, String> get keys => {
    for (final k in json['keys'] as List? ?? const [])
      if (k is Map) '${k['key']}': '${k['label']}',
  };

  IrAcView? get ac =>
      json['ac'] is Map ? IrAcView(Json.from(json['ac'] as Map)) : null;
}

/// An air conditioner's options and last state.
class IrAcView {
  const IrAcView(this.json);

  final Json json;

  List<String> get modes => [
    for (final m in json['modes'] as List? ?? const []) '$m',
  ];
  List<String> get fans => [
    for (final f in json['fans'] as List? ?? const []) '$f',
  ];
  int get minTemperature => json['minTemperature'] as int? ?? 16;
  int get maxTemperature => json['maxTemperature'] as int? ?? 30;

  Json get state => Json.from(json['state'] as Map? ?? const {});
  bool get power => state['power'] == true;
  String get mode => '${state['mode'] ?? 'cool'}';
  int get temperature => state['temperature'] as int? ?? 24;
  String get fan => '${state['fan'] ?? 'auto'}';
  bool get swing => state['swing'] == true;
}
