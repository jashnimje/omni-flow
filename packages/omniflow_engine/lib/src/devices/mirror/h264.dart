import 'dart:typed_data';

/// NAL unit types the mirror reads (ITU-T H.264 table 7-1).
abstract final class H264Nal {
  static const slice = 1;
  static const idr = 5;
  static const sps = 7;
  static const pps = 8;
}

/// The longest SPS kept for parsing. A real one is a few dozen bytes.
const _maxSps = 512;

/// Watches an H.264 Annex B byte stream as it passes, chunk by chunk:
/// counts the pictures and reads the picture size from each SPS. Nothing is
/// copied except the SPS itself, so it can sit in the path of a live stream.
class H264Scanner {
  H264Scanner({this.onSize});

  /// Runs when an SPS gives a picture size other than the last one, which
  /// is the first SPS and then a rotation.
  final void Function(int width, int height)? onSize;

  /// Pictures seen: slices with `first_mb_in_slice` 0, one per frame.
  int frames = 0;

  /// Key frames among [frames].
  int keyFrames = 0;
  int bytes = 0;
  int? width;
  int? height;

  var _zeros = 0;
  var _header = false;
  var _sliceType = 0;
  BytesBuilder? _sps;

  void add(List<int> chunk) {
    bytes += chunk.length;
    for (final b in chunk) {
      if (_sliceType != 0) {
        // ue(v) 0 is the single bit 1, so a first slice starts with a set
        // top bit.
        if (b & 0x80 != 0) {
          frames++;
          if (_sliceType == H264Nal.idr) keyFrames++;
        }
        _sliceType = 0;
      } else if (_header) {
        _header = false;
        final type = b & 0x1f;
        if (type == H264Nal.slice || type == H264Nal.idr) _sliceType = type;
        if (type == H264Nal.sps) _sps = BytesBuilder()..addByte(b);
        _zeros = 0;
        continue;
      }
      if (b == 1 && _zeros >= 2) {
        _endSps();
        _header = true;
        _zeros = 0;
        continue;
      }
      _sps?.addByte(b);
      if (_sps != null && _sps!.length > _maxSps) _sps = null;
      _zeros = b == 0 ? _zeros + 1 : 0;
    }
  }

  void _endSps() {
    final sps = _sps;
    _sps = null;
    if (sps == null) return;
    var raw = sps.takeBytes();
    // The zeros of the start code that ended it were taken in too.
    var end = raw.length;
    while (end > 1 && raw[end - 1] == 0) {
      end--;
    }
    raw = Uint8List.sublistView(raw, 0, end);
    final size = parseH264SpsSize(raw);
    if (size == null) return;
    if (size.$1 == width && size.$2 == height) return;
    width = size.$1;
    height = size.$2;
    onSize?.call(size.$1, size.$2);
  }
}

/// The displayed picture size an SPS NAL unit (header byte included, no
/// start code) gives, after cropping, or null when it does not parse.
/// Follows ITU-T H.264 section 7.3.2.1.1.
(int, int)? parseH264SpsSize(Uint8List nal) {
  if (nal.isEmpty || nal[0] & 0x1f != H264Nal.sps) return null;
  final r = _Bits(_unescape(Uint8List.sublistView(nal, 1)));
  try {
    final profile = r.bits(8);
    r.bits(16);
    r.ue();
    var chroma = 1;
    var separatePlanes = false;
    const highProfiles = {100, 110, 122, 244, 44, 83, 86, 118, 128, 138, 139};
    if (highProfiles.contains(profile) || profile == 134 || profile == 135) {
      chroma = r.ue();
      if (chroma == 3) separatePlanes = r.bit() == 1;
      r.ue();
      r.ue();
      r.bit();
      if (r.bit() == 1) {
        for (var i = 0; i < (chroma == 3 ? 12 : 8); i++) {
          if (r.bit() == 1) _skipScalingList(r, i < 6 ? 16 : 64);
        }
      }
    }
    r.ue();
    final pocType = r.ue();
    if (pocType == 0) {
      r.ue();
    } else if (pocType == 1) {
      r.bit();
      r.se();
      r.se();
      final cycle = r.ue();
      if (cycle > 255) return null;
      for (var i = 0; i < cycle; i++) {
        r.se();
      }
    }
    r.ue();
    r.bit();
    final widthMbs = r.ue() + 1;
    final heightUnits = r.ue() + 1;
    final frameMbsOnly = r.bit();
    if (frameMbsOnly == 0) r.bit();
    r.bit();
    var (left, right, top, bottom) = (0, 0, 0, 0);
    if (r.bit() == 1) {
      left = r.ue();
      right = r.ue();
      top = r.ue();
      bottom = r.ue();
    }
    final arrayType = separatePlanes ? 0 : chroma;
    final cropX = arrayType == 0 || chroma == 3 ? 1 : 2;
    final cropY = (arrayType == 1 ? 2 : 1) * (2 - frameMbsOnly);
    final width = widthMbs * 16 - cropX * (left + right);
    final height =
        (2 - frameMbsOnly) * heightUnits * 16 - cropY * (top + bottom);
    if (width <= 0 || height <= 0 || width > 16384 || height > 16384) {
      return null;
    }
    return (width, height);
  } on RangeError {
    return null;
  }
}

void _skipScalingList(_Bits r, int size) {
  var last = 8;
  var next = 8;
  for (var j = 0; j < size; j++) {
    if (next != 0) next = (last + r.se() + 256) % 256;
    last = next == 0 ? last : next;
  }
}

/// [rbsp] with the emulation prevention bytes (`00 00 03`) taken out.
Uint8List _unescape(Uint8List data) {
  final out = BytesBuilder(copy: false);
  var zeros = 0;
  for (final b in data) {
    if (zeros >= 2 && b == 3) {
      zeros = 0;
      continue;
    }
    out.addByte(b);
    zeros = b == 0 ? zeros + 1 : 0;
  }
  return out.takeBytes();
}

class _Bits {
  _Bits(this._data);

  final Uint8List _data;
  var _at = 0;

  int bit() {
    final byte = _at >> 3;
    if (byte >= _data.length) throw RangeError('past the end of the SPS');
    final b = (_data[byte] >> (7 - (_at & 7))) & 1;
    _at++;
    return b;
  }

  int bits(int n) {
    var v = 0;
    for (var i = 0; i < n; i++) {
      v = (v << 1) | bit();
    }
    return v;
  }

  /// Exp-Golomb, unsigned.
  int ue() {
    var zeros = 0;
    while (bit() == 0) {
      if (++zeros > 31) throw RangeError('bad Exp-Golomb code');
    }
    return (1 << zeros) - 1 + bits(zeros);
  }

  /// Exp-Golomb, signed.
  int se() {
    final k = ue();
    return k.isOdd ? (k + 1) ~/ 2 : -(k ~/ 2);
  }
}
