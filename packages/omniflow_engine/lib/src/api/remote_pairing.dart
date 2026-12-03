import 'dart:async';
import 'dart:io';

import 'api_error.dart';
import 'command_args.dart';
import 'engine_core.dart';
import '../devices/atv/atv_link.dart';
import '../devices/atv/atv_messages.dart' show atvPairingCodePattern;
import '../devices/device.dart';
import '../devices/tv/tv_socket.dart' show TvCertificateMismatchException;
import '../manifest/driver_manifest.dart';
import '../transports/udp_transport.dart' show TransportTimeoutException;

/// Pairs [device] over the Android TV Remote protocol v2 in two calls:
/// `{id}` makes the TV show a code, and `{id, code}` answers it. Used by
/// `device.pair` for an `android_tv_remote` thing and by `remote.pair` for
/// an Android TV over ADB that gains the remote route. The code is never
/// stored, logged or put in an error.
Future<Map<String, Object?>> pairWithCode(
  EngineCore core,
  Device device,
  DriverManifest manifest,
  Map<String, Object?> args,
) async {
  final name = device.name.isEmpty ? device.id : device.name;
  final code = args['code'];
  try {
    if (code == null) {
      await core.atv.pairStart(device, manifest);
      return {
        'paired': false,
        'needsCode': true,
        'message':
            '$name shows a code of six letters and digits. Type it in to '
            'finish pairing',
      };
    }
    if (code is! String || !atvPairingCodePattern.hasMatch(code.trim())) {
      throw ApiError(
        'invalid',
        'code is the six letters and digits $name shows',
      );
    }
    await core.atv.pairFinish(device, manifest, code.trim());
    return {
      'paired': true,
      'message': '$name is paired. Its remote works without developer mode',
    };
  } on AtvPairingException catch (e) {
    throw ApiError(
      'pairing_failed',
      e.wrongCode
          ? '${e.message}. Check the code on $name and type it again'
          : e.message,
    );
  } on TransportTimeoutException {
    throw ApiError(
      'timeout',
      '$name did not answer. Check it is on and on this Wi-Fi',
    );
  } on SocketException catch (e) {
    throw ApiError(
      'timeout',
      '$name could not be reached (${e.osError?.message ?? e.message})',
    );
  } on TvCertificateMismatchException catch (e) {
    throw ApiError('certificate_mismatch', e.message);
  }
}

/// `remote.pair {id, code?}` for a device whose driver has no code pairing
/// of its own (an Android TV over ADB): the remote becomes a second route.
Future<Map<String, Object?>> pairRemoteRoute(
  EngineCore core,
  Map<String, Object?> args,
) async {
  final device = await core.device(stringArg(args, 'id'));
  final manifest =
      core.registry[device.driverId] ??
      (throw ApiError('not_found', 'no driver ${device.driverId}'));
  final type = manifest.transport.type;
  if (type != TransportType.atvremote &&
      !(type == TransportType.adb && manifest.category != 'phone')) {
    throw ApiError(
      'invalid',
      '${device.id} is not an Android TV, so it has no remote to pair',
    );
  }
  return {
    'id': device.id,
    'method': PairingMethod.code.wireName,
    ...await pairWithCode(core, device, manifest, args),
  };
}
