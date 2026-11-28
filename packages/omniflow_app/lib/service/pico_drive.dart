import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

/// What a look for the drive a Pico W shows in BOOTSEL mode found: whether
/// a removable drive named RPI-RP2 is mounted, and how many removable
/// drives there are at all.
typedef PicoDriveFind = ({bool found, int drives});

/// The folder the user picked: its tree URI, and whether it holds the
/// `INFO_UF2.TXT` of an RP2040 boot drive.
typedef PicoDrivePick = ({String uri, bool pico});

/// Why writing to the drive failed, in plain words.
class PicoDriveException implements Exception {
  const PicoDriveException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The phone side of flashing a Pico W: the RPI-RP2 drive it shows over a
/// USB OTG adapter while BOOTSEL is held, picked in Android's folder
/// picker, and the UF2 written into it.
abstract interface class PicoDrive {
  Future<PicoDriveFind> find();

  /// Opens the folder picker, at the Pico's drive when Android knows it.
  /// Null when the user closed it without picking.
  Future<PicoDrivePick?> pick();

  /// Writes [image] to the drive at [uri] as `omniflow.uf2`. The Pico
  /// restarts as soon as it has the last block. Throws [PicoDriveException].
  Future<void> write(String uri, Uint8List image);
}

/// For tests and phones that cannot pick a USB drive.
class NoPicoDrive implements PicoDrive {
  const NoPicoDrive();

  @override
  Future<PicoDriveFind> find() async => (found: false, drives: 0);

  @override
  Future<PicoDrivePick?> pick() async => null;

  @override
  Future<void> write(String uri, Uint8List image) async =>
      throw const PicoDriveException('This phone cannot write to a USB drive.');
}

/// The main activity's `omniflow/uf2_drive` channel (`Uf2DriveBridge.kt`).
class ChannelPicoDrive implements PicoDrive {
  const ChannelPicoDrive();

  static const channel = MethodChannel('omniflow/uf2_drive');

  @override
  Future<PicoDriveFind> find() async {
    try {
      final r = await channel.invokeMapMethod<String, Object?>('find');
      return (
        found: r?['found'] == true,
        drives: (r?['drives'] as num?)?.toInt() ?? 0,
      );
    } on PlatformException {
      return (found: false, drives: 0);
    } on MissingPluginException {
      return (found: false, drives: 0);
    }
  }

  @override
  Future<PicoDrivePick?> pick() async {
    try {
      final r = await channel.invokeMapMethod<String, Object?>('pick');
      if (r == null || r['uri'] is! String) return null;
      return (uri: r['uri'] as String, pico: r['pico'] == true);
    } on PlatformException catch (e) {
      throw PicoDriveException(
        e.code == 'no_picker'
            ? 'This phone has no folder picker to choose the drive with.'
            : 'The drive could not be opened.',
      );
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<void> write(String uri, Uint8List image) async {
    try {
      await channel.invokeMethod<Object?>('write', {
        'uri': uri,
        'bytes': image,
      });
    } on PlatformException {
      throw const PicoDriveException(
        'The program could not be written to the drive.',
      );
    } on MissingPluginException {
      throw const PicoDriveException('This phone cannot write to a USB drive.');
    }
  }
}

/// The Pico W program the app carries and its expected checksum, from
/// `assets/firmware/firmware.json`, which `tool/firmware_assets.dart`
/// writes next to the images.
const picoFirmwareAsset = 'assets/firmware/pico_w.uf2';
const firmwareManifestAsset = 'assets/firmware/firmware.json';

/// The UF2 family id of the RP2040.
const rp2040Family = 0xE48BFF56;

/// Why [image] is not a whole UF2 for an RP2040, or null when it is: every
/// 512-byte block has both start magics and the end magic, the blocks
/// count up to the total each one names, and a block that names a family
/// names the RP2040.
String? uf2Problem(Uint8List image) {
  if (image.isEmpty || image.length % 512 != 0) {
    return 'it is not made of whole 512-byte blocks';
  }
  final data = ByteData.sublistView(image);
  final blocks = image.length ~/ 512;
  for (var i = 0; i < blocks; i++) {
    final at = i * 512;
    if (data.getUint32(at, Endian.little) != 0x0A324655 ||
        data.getUint32(at + 4, Endian.little) != 0x9E5D5157 ||
        data.getUint32(at + 508, Endian.little) != 0x0AB16F30) {
      return 'block $i is not a UF2 block';
    }
    final flags = data.getUint32(at + 8, Endian.little);
    if (flags & 0x2000 != 0 &&
        data.getUint32(at + 28, Endian.little) != rp2040Family) {
      return 'block $i is for another chip';
    }
    if (data.getUint32(at + 20, Endian.little) != i ||
        data.getUint32(at + 24, Endian.little) != blocks) {
      return 'block $i is out of order';
    }
  }
  return null;
}

/// The Pico W program, checked: its SHA-256 matches the manifest the
/// release built it with, and it is a whole RP2040 UF2. [error] says what
/// is wrong in plain words when it is not.
typedef CheckedFirmware = ({Uint8List? image, String? error, int bytes});

Future<CheckedFirmware> loadPicoFirmware(AssetBundle bundle) async {
  final Uint8List image;
  final Map<String, Object?> manifest;
  try {
    image = (await bundle.load(picoFirmwareAsset)).buffer.asUint8List();
    manifest = Map<String, Object?>.from(
      jsonDecode(await bundle.loadString(firmwareManifestAsset)) as Map,
    );
  } on Object {
    return (
      image: null,
      error: 'This copy of the app has no firmware for the Pico W.',
      bytes: 0,
    );
  }
  final expected = (manifest['pico_w'] as Map?)?['sha256'];
  if (expected is! String) {
    return (
      image: null,
      error:
          'This copy of the app cannot check its Pico W program, so it is '
          'not written. Get the app from the latest release.',
      bytes: image.length,
    );
  }
  final actual = sha256.convert(image).toString();
  final problem = uf2Problem(image);
  if (actual != expected.toLowerCase() || problem != null) {
    return (
      image: null,
      error:
          'The Pico W program in this copy of the app is damaged, so it is '
          'not written. Install the app again from the latest release.',
      bytes: image.length,
    );
  }
  return (image: image, error: null, bytes: image.length);
}
