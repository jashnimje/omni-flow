import 'ac_protocols.dart';
import 'ir_protocols.dart';

/// What a codeset drives.
enum IrKind {
  tv('tv', 'TV'),
  stb('stb', 'Set-top box'),
  ac('ac', 'Air conditioner');

  const IrKind(this.wireName, this.label);

  final String wireName;
  final String label;

  static IrKind? fromWire(Object? name) =>
      values.where((k) => k.wireName == name).firstOrNull;
}

/// The remote keys a TV or set-top box codeset can have, in the order a
/// remote shows them, with their labels. Each is a capability of the
/// `ir_remote` driver; the digits are sent by `channel_number`.
const irKeys = <String, String>{
  'power': 'Power',
  'power_on': 'Power on',
  'power_off': 'Power off',
  'input': 'Input',
  'home': 'Home',
  'menu': 'Menu',
  'up': 'Up',
  'down': 'Down',
  'left': 'Left',
  'right': 'Right',
  'ok': 'OK',
  'back': 'Back',
  'exit': 'Exit',
  'info': 'Info',
  'volume_up': 'Volume up',
  'volume_down': 'Volume down',
  'mute': 'Mute',
  'channel_up': 'Channel up',
  'channel_down': 'Channel down',
  'digit_0': '0',
  'digit_1': '1',
  'digit_2': '2',
  'digit_3': '3',
  'digit_4': '4',
  'digit_5': '5',
  'digit_6': '6',
  'digit_7': '7',
  'digit_8': '8',
  'digit_9': '9',
};

/// One brand's codes in one protocol, or one AC protocol.
class IrCodeset {
  const IrCodeset({
    required this.id,
    required this.kind,
    required this.brand,
    required this.name,
    required this.source,
    required this.checked,
    this.keys = const {},
    this.ac,
  });

  /// `tv.samsung`: the kind, a dot, the brand and, for a second codeset of
  /// the same brand, what sets it apart.
  final String id;
  final IrKind kind;
  final String brand;
  final String name;
  final Map<String, IrCode> keys;
  final AcProtocol? ac;

  /// Where the numbers come from, in a few words. `SOURCES.md` has the
  /// whole list.
  final String source;

  /// Whether the numbers were read against that source when the codeset
  /// was written. An unchecked codeset is the one people most often report
  /// for that brand; the add flow tests a key either way.
  final bool checked;

  bool get hasDigits => keys.containsKey('digit_0');

  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind.wireName,
    'brand': brand,
    'name': name,
    'protocol': ac?.id ?? keys.values.first.protocol.wireName,
    'keys': [
      for (final k in irKeys.keys)
        if (keys.containsKey(k)) k,
    ],
    if (ac case final ac?) 'ac': ac.toJson(),
    'source': source,
    'checked': checked,
  };
}

/// Brands with no codeset: no source for their codes could be stated
/// (`SOURCES.md`). The add flow still lists them, and says to learn the
/// remote with a board that has an IR receiver.
const irBrandsToLearn = {
  IrKind.tv: ['TCL', 'Hisense', 'Mi', 'OnePlus', 'Vu'],
};

Map<String, IrCode> _digits(
  int Function(int digit) command,
  IrCode Function(int) code,
) => {for (var d = 0; d <= 9; d++) 'digit_$d': code(command(d))};

/// Samsung TVs: Samsung32, device 7.
final _samsung = <String, IrCode>{
  for (final MapEntry(:key, :value) in {
    'power': 0x02,
    'power_on': 0x99,
    'power_off': 0x98,
    'input': 0x01,
    'home': 0x79,
    'menu': 0x1A,
    'up': 0x60,
    'down': 0x61,
    'left': 0x65,
    'right': 0x62,
    'ok': 0x68,
    'back': 0x58,
    'exit': 0x2D,
    'info': 0x1F,
    'volume_up': 0x07,
    'volume_down': 0x0B,
    'mute': 0x0F,
    'channel_up': 0x12,
    'channel_down': 0x10,
  }.entries)
    key: IrCode.samsung32(0x07, value),
  ..._digits(
    (d) =>
        const [0x11, 0x04, 0x05, 0x06, 0x08, 0x09, 0x0A, 0x0C, 0x0D, 0x0E][d],
    (c) => IrCode.samsung32(0x07, c),
  ),
};

/// LG TVs: NEC, address 4.
final _lg = <String, IrCode>{
  for (final MapEntry(:key, :value) in {
    'power': 0x08,
    'power_on': 0xC4,
    'power_off': 0xC5,
    'input': 0x0B,
    'home': 0x7C,
    'menu': 0x43,
    'up': 0x40,
    'down': 0x41,
    'left': 0x07,
    'right': 0x06,
    'ok': 0x44,
    'back': 0x28,
    'exit': 0x5B,
    'info': 0xAA,
    'volume_up': 0x02,
    'volume_down': 0x03,
    'mute': 0x09,
    'channel_up': 0x00,
    'channel_down': 0x01,
  }.entries)
    key: IrCode.nec(0x04, value),
  ..._digits((d) => 0x10 + d, (c) => IrCode.nec(0x04, c)),
};

/// Sony TVs: SIRC 12-bit, device 1, from Sony's IRCC list for BRAVIA
/// (type 1 codes); Back is a 15-bit code on device 0x97 (type 2).
final _sony = <String, IrCode>{
  for (final MapEntry(:key, :value) in {
    'power': 0x15,
    'power_off': 0x2F,
    'input': 0x25,
    'home': 0x60,
    'up': 0x74,
    'down': 0x75,
    'left': 0x34,
    'right': 0x33,
    'ok': 0x65,
    'info': 0x3A,
    'volume_up': 0x12,
    'volume_down': 0x13,
    'mute': 0x14,
    'channel_up': 0x10,
    'channel_down': 0x11,
  }.entries)
    key: IrCode.sirc(12, 0x01, value),
  'back': const IrCode.sirc(15, 0x97, 0x23),
  // Num1 is 0 and Num0 is 9 in the IRCC list.
  ..._digits((d) => d == 0 ? 9 : d - 1, (c) => IrCode.sirc(12, 0x01, c)),
};

/// Panasonic TVs: Kaseikyo, vendor 0x2002, address 8.
final _panasonic = <String, IrCode>{
  for (final MapEntry(:key, :value) in {
    'power': 0x3D,
    'input': 0x05,
    'menu': 0x52,
    'up': 0x4A,
    'down': 0x4B,
    'left': 0x4E,
    'right': 0x4F,
    'ok': 0x49,
    'back': 0x2B,
    'volume_up': 0x20,
    'volume_down': 0x21,
    'mute': 0x32,
    'channel_up': 0x34,
    'channel_down': 0x35,
  }.entries)
    key: IrCode.kaseikyo(0x008, value),
  ..._digits((d) => d == 0 ? 0x19 : 0x0F + d, (c) => IrCode.kaseikyo(0x008, c)),
};

/// Philips TVs on RC5, system 0, from the RC5 command tables.
final _philipsRc5 = <String, IrCode>{
  for (final MapEntry(:key, :value) in {
    'power': 12,
    'input': 56,
    'menu': 82,
    'up': 80,
    'down': 81,
    'left': 85,
    'right': 86,
    'ok': 87,
    'info': 15,
    'volume_up': 16,
    'volume_down': 17,
    'mute': 13,
    'channel_up': 32,
    'channel_down': 33,
  }.entries)
    key: IrCode.rc5(0, value),
  ..._digits((d) => d, (c) => IrCode.rc5(0, c)),
};

/// Philips TVs on RC6 mode 0, address 0, with the command numbers RC5
/// gives the same keys.
final _philipsRc6 = <String, IrCode>{
  for (final MapEntry(:key, :value) in {
    'power': 0x0C,
    'volume_up': 0x10,
    'volume_down': 0x11,
    'mute': 0x0D,
    'channel_up': 0x20,
    'channel_down': 0x21,
  }.entries)
    key: IrCode.rc6(0, value),
  ..._digits((d) => d, (c) => IrCode.rc6(0, c)),
};

/// Toshiba TVs with the CT-90405 remote: NEC, address 0x40.
final _toshiba = <String, IrCode>{
  for (final MapEntry(:key, :value) in {
    'power': 0x12,
    'input': 0x14,
    'menu': 0x5B,
    'up': 0x19,
    'down': 0x1D,
    'left': 0x42,
    'right': 0x40,
    'ok': 0x21,
    'back': 0x64,
    'exit': 0x43,
    'info': 0x16,
    'volume_up': 0x1A,
    'volume_down': 0x1E,
    'mute': 0x10,
    'channel_up': 0x1B,
    'channel_down': 0x1F,
  }.entries)
    key: IrCode.nec(0x40, value),
  ..._digits((d) => d, (c) => IrCode.nec(0x40, c)),
};

/// Android TV boxes with the Beelink GS1 style remote: NEC, address 0x80.
final _androidBox = <String, IrCode>{
  for (final MapEntry(:key, :value) in {
    'power': 0x51,
    'home': 0x53,
    'menu': 0x49,
    'up': 0x26,
    'down': 0x28,
    'left': 0x25,
    'right': 0x27,
    'ok': 0x0D,
    'back': 0x1B,
    'volume_up': 0x4E,
    'volume_down': 0x56,
    'mute': 0x4D,
    'channel_up': 0x41,
    'channel_down': 0x42,
  }.entries)
    key: IrCode.nec(0x80, value),
  ..._digits((d) => 0x30 + d, (c) => IrCode.nec(0x80, c)),
};

/// Dreambox satellite receivers (RC10 remote): NEC, address 0x32.
final _dreambox = <String, IrCode>{
  for (final MapEntry(:key, :value) in {
    'power': 0x00,
    'menu': 0x12,
    'up': 0x11,
    'down': 0x17,
    'left': 0x13,
    'right': 0x15,
    'ok': 0x14,
    'exit': 0x1D,
    'info': 0x10,
    'volume_up': 0x19,
    'volume_down': 0x1C,
    'mute': 0x1A,
  }.entries)
    key: IrCode.nec(0x32, value),
  ..._digits((d) => d == 0 ? 0x0B : d, (c) => IrCode.nec(0x32, c)),
};

const _ircc = 'Sony IRCC code list (pro-bravia.sony.net)';
const _kernel = 'Linux kernel rc keymap';
const _esp = 'IRremoteESP8266 protocol notes and test vectors';

/// Every codeset, in the order the add flow tries them for a brand.
final List<IrCodeset> irLibrary = List.unmodifiable([
  IrCodeset(
    id: 'tv.samsung',
    kind: IrKind.tv,
    brand: 'Samsung',
    name: 'Samsung TV',
    keys: _samsung,
    source: 'Samsung32 device 7, widely published codes',
    checked: false,
  ),
  IrCodeset(
    id: 'tv.lg',
    kind: IrKind.tv,
    brand: 'LG',
    name: 'LG TV',
    keys: _lg,
    source: 'NEC address 4, LG display manuals',
    checked: false,
  ),
  IrCodeset(
    id: 'tv.sony',
    kind: IrKind.tv,
    brand: 'Sony',
    name: 'Sony BRAVIA',
    keys: _sony,
    source: _ircc,
    checked: true,
  ),
  IrCodeset(
    id: 'tv.panasonic',
    kind: IrKind.tv,
    brand: 'Panasonic',
    name: 'Panasonic TV',
    keys: _panasonic,
    source: 'Kaseikyo vendor 0x2002 address 8, widely published codes',
    checked: false,
  ),
  IrCodeset(
    id: 'tv.philips',
    kind: IrKind.tv,
    brand: 'Philips',
    name: 'Philips TV (RC6)',
    keys: _philipsRc6,
    source: 'RC6 mode 0, address 0, RC5 command numbers',
    checked: false,
  ),
  IrCodeset(
    id: 'tv.philips_rc5',
    kind: IrKind.tv,
    brand: 'Philips',
    name: 'Philips TV (RC5, older sets)',
    keys: _philipsRc5,
    source: 'RC5 command tables (Wikipedia RC-5, from Philips)',
    checked: true,
  ),
  IrCodeset(
    id: 'tv.toshiba',
    kind: IrKind.tv,
    brand: 'Toshiba',
    name: 'Toshiba TV (CT-90405 remote)',
    keys: _toshiba,
    source: '$_kernel rc-ct-90405',
    checked: true,
  ),
  IrCodeset(
    id: 'stb.android_box',
    kind: IrKind.stb,
    brand: 'Android TV box',
    name: 'Android TV box (Beelink style remote)',
    keys: _androidBox,
    source: '$_kernel rc-beelink-gs1',
    checked: true,
  ),
  IrCodeset(
    id: 'stb.dreambox',
    kind: IrKind.stb,
    brand: 'Dreambox',
    name: 'Dreambox receiver (RC10 remote)',
    keys: _dreambox,
    source: '$_kernel rc-dreambox',
    checked: true,
  ),
  const IrCodeset(
    id: 'ac.lg',
    kind: IrKind.ac,
    brand: 'LG',
    name: 'LG air conditioner (28 bit)',
    ac: LgAc(),
    source: _esp,
    checked: true,
  ),
  const IrCodeset(
    id: 'ac.samsung',
    kind: IrKind.ac,
    brand: 'Samsung',
    name: 'Samsung air conditioner',
    ac: SamsungAc(),
    source: _esp,
    checked: true,
  ),
  const IrCodeset(
    id: 'ac.voltas',
    kind: IrKind.ac,
    brand: 'Voltas',
    name: 'Voltas air conditioner',
    ac: VoltasAc(),
    source: _esp,
    checked: true,
  ),
]);

/// The codeset called [id], or null.
IrCodeset? irCodeset(String id) =>
    irLibrary.where((c) => c.id == id).firstOrNull;
