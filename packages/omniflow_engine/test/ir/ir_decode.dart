/// Decoders written straight from the protocol descriptions, apart from
/// the encoders, so a test reads a pattern back the way a receiver would.
library;

/// Pulse distance bits after a header: each bit is a mark and a space,
/// and a space longer than [threshold] is a 1. Bits come back in the
/// order they were sent.
List<int> pulseDistanceBits(
  List<int> pattern, {
  required int from,
  required int count,
  required int threshold,
}) => [
  for (var i = 0; i < count; i++) pattern[from + 2 * i + 1] > threshold ? 1 : 0,
];

/// Bits (first sent first) packed into bytes least significant bit first.
List<int> lsbBytes(List<int> bits) => [
  for (var b = 0; b + 8 <= bits.length; b += 8)
    [for (var i = 0; i < 8; i++) bits[b + i] << i].fold(0, (a, v) => a | v),
];

/// Bits (first sent first) packed into bytes most significant bit first.
List<int> msbBytes(List<int> bits) => [
  for (var b = 0; b + 8 <= bits.length; b += 8)
    [for (var i = 0; i < 8; i++) bits[b + i] << (7 - i)]
        .fold(0, (a, v) => a | v),
];

/// Bits (first sent first) as one number, the first bit highest: the
/// "hex" form remote lists print.
int msbValue(List<int> bits) => bits.fold(0, (a, b) => (a << 1) | b);

/// A bi-phase pattern as half-bit levels of [half] us, starting with an
/// optional leading idle half (RC5's first half is a space).
List<int> halves(List<int> pattern, int half, {bool leadingSpace = false}) {
  final out = <int>[if (leadingSpace) 0];
  for (var i = 0; i < pattern.length; i++) {
    final n = (pattern[i] / half).round();
    for (var j = 0; j < n; j++) {
      out.add(i.isEven ? 1 : 0);
    }
  }
  return out;
}

/// RC5's 14-bit word: a 0 is mark then space, a 1 space then mark.
int rc5WordOf(List<int> pattern) {
  final h = halves(pattern, 889, leadingSpace: true);
  while (h.length < 28) {
    h.add(0);
  }
  var word = 0;
  for (var bit = 0; bit < 14; bit++) {
    final first = h[2 * bit];
    final second = h[2 * bit + 1];
    if (first == second) throw StateError('not bi-phase at bit $bit');
    word = (word << 1) | second;
  }
  return word;
}

/// RC6 mode 0's fields: after the 6t leader and 2t space, a 1 is mark then
/// space. Returns (start, mode, toggle, address, command).
(int, int, int, int, int) rc6FieldsOf(List<int> pattern) {
  if ((pattern[0] - 2666).abs() > 50 || (pattern[1] - 889).abs() > 50) {
    throw StateError('no RC6 leader');
  }
  final h = halves(pattern.sublist(2), 444);
  // halves() counts from a mark; the leader's space ended the leader, and
  // the start bit (a 1) begins with a mark.
  while (h.length < 2 * 21 + 2) {
    h.add(0);
  }
  var i = 0;
  int bit({int width = 1}) {
    final first = h[i];
    final second = h[i + width];
    if (first == second) throw StateError('not bi-phase at half $i');
    i += 2 * width;
    return first;
  }

  final start = bit();
  var mode = 0;
  for (var m = 0; m < 3; m++) {
    mode = (mode << 1) | bit();
  }
  final toggle = bit(width: 2);
  var address = 0;
  for (var b = 0; b < 8; b++) {
    address = (address << 1) | bit();
  }
  var command = 0;
  for (var b = 0; b < 8; b++) {
    command = (command << 1) | bit();
  }
  return (start, mode, toggle, address, command);
}

/// The SIRC value of one frame (bit 0 first), read from the marks.
int sircValueOf(List<int> frame, int bits) {
  var value = 0;
  for (var i = 0; i < bits; i++) {
    if (frame[2 + 2 * i] > 900) value |= 1 << i;
  }
  return value;
}
