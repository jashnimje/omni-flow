import '../../api/api_error.dart';
import '../../api/command_args.dart';
import '../../manifest/driver_manifest.dart';
import '../../manifest/driver_registry.dart';
import '../../storage/secret_store.dart';
import '../device.dart';
import 'tuya_cloud_client.dart';

/// Where the cloud sign-in is kept, apart from every device's secrets.
const tuyaCloudRegionSecret = 'tuya/cloud/region';
const tuyaCloudAccessIdSecret = 'tuya/cloud/accessId';
const tuyaCloudAccessSecretSecret = 'tuya/cloud/accessSecret';
const tuyaCloudKeepSecret = 'tuya/cloud/keep';

const _signInKeys = [
  tuyaCloudRegionSecret,
  tuyaCloudAccessIdSecret,
  tuyaCloudAccessSecretSecret,
  tuyaCloudKeepSecret,
];

/// A Tuya device id: letters and digits, so it is safe in a URL path.
final _devIdPattern = RegExp(r'^[A-Za-z0-9]{6,64}$');

/// A Tuya local key: 16 printable characters, never a control character.
final _localKeyPattern = RegExp(r'^[\x21-\x7e]{8,64}$');

/// The `tuya.cloud.*` commands: fetching Tuya and Wipro local keys through
/// the user's own Tuya IoT Platform cloud project, opt-in per device (design
/// doc Decision 3).
///
/// The sign-in (region, Access ID and Access Secret) lives only in the
/// [SecretStore], under `tuya/cloud/...`, and is used only to list the
/// linked app account's devices and read the local keys of the devices the
/// user picks. Unless the user kept it, it is deleted right after a fetch.
/// A key goes into the device's `localKey` secret through [setSecret], the
/// `secret.set` handler, so its connection is reset the same way, and no
/// command result ever holds a key or the Access Secret.
class TuyaCloudCommands {
  TuyaCloudCommands({
    required this._secrets,
    required this._devices,
    required this._registry,
    required this._setSecret,
    Uri Function(String region)? endpoint,
    this._clock,
  }) : _endpoint = endpoint ?? TuyaCloudClient.endpointFor;

  final SecretStore _secrets;
  final DeviceStore _devices;
  final DriverRegistry _registry;
  final CommandHandler _setSecret;
  final Uri Function(String region) _endpoint;
  final DateTime Function()? _clock;

  /// The signed-in client, kept for its token while the sign-in is stored.
  TuyaCloudClient? _client;

  Map<String, CommandHandler> get commands => {
    'tuya.cloud.signin': signIn,
    'tuya.cloud.devices': list,
    'tuya.cloud.fetch': fetch,
    'tuya.cloud.forget': forget,
    'tuya.cloud.status': status,
  };

  /// `{region, accessId, accessSecret, keep?}` -> `{signedIn, region,
  /// keep}`. Checks the keys with the cloud before storing them.
  Future<Map<String, Object?>> signIn(Map<String, Object?> args) async {
    final region = stringArg(args, 'region').trim().toLowerCase();
    if (!tuyaCloudRegions.containsKey(region)) {
      throw ApiError(
        'invalid',
        'region must be one of ${tuyaCloudRegions.keys.join(', ')}',
      );
    }
    final accessId = stringArg(args, 'accessId').trim();
    final accessSecret = stringArg(args, 'accessSecret').trim();
    if (accessId.length > 64 || accessSecret.length > 128) {
      throw ApiError('invalid', 'that Access ID or Secret is too long');
    }
    final keep = args['keep'] == true;
    final client = _newClient(region, accessId, accessSecret);
    try {
      await client.signIn();
    } on TuyaCloudException catch (e) {
      throw _cloudError(e);
    }
    _client?.close();
    _client = client;
    await _secrets.write(tuyaCloudRegionSecret, region);
    await _secrets.write(tuyaCloudAccessIdSecret, accessId);
    await _secrets.write(tuyaCloudAccessSecretSecret, accessSecret);
    await _secrets.write(tuyaCloudKeepSecret, keep ? 'true' : 'false');
    return {'signedIn': true, 'region': region, 'keep': keep};
  }

  /// `{}` -> `{devices: [{id, name, product, productId?, category?, ip?,
  /// online?, thing?: {id, name}, hasKey}]}`: the linked app account's
  /// devices and the OmniFlow thing each one is, matched by its Tuya id.
  Future<Map<String, Object?>> list(Map<String, Object?> _) async {
    final client = await _signedIn();
    final cloud = await _cloudDevices(client);
    final things = await _tuyaThings();
    return {
      'devices': [
        for (final d in cloud)
          if (d['id'] case final String id when id.isNotEmpty)
            {
              'id': id,
              'name': '${d['name'] ?? id}',
              'product': '${d['product_name'] ?? d['category'] ?? ''}',
              if (d['product_id'] case final String p) 'productId': p,
              if (d['category'] case final String c) 'category': c,
              // The cloud gives the home's public address, which is still
              // a hint the user may know.
              if (d['ip'] case final String ip when ip.isNotEmpty) 'ip': ip,
              if (d['online'] case final bool online) 'online': online,
              if (_match(things, id) case final t?) ...{
                'thing': {'id': t.id, 'name': t.name},
                'hasKey':
                    (await _secrets.read(deviceSecretKey(t.id, 'localKey')))
                        ?.isNotEmpty ==
                    true,
              } else
                'hasKey': false,
            },
      ],
    };
  }

  /// `{ids: [thing ids]}` -> `{fetched: [thing ids], failed: [{id,
  /// reason}], forgotten}`. Stores each picked thing's local key, and
  /// deletes the sign-in afterwards unless it was kept.
  Future<Map<String, Object?>> fetch(Map<String, Object?> args) async {
    final raw = args['ids'];
    if (raw is! List || raw.isEmpty || raw.any((e) => e is! String)) {
      throw ApiError('invalid', 'ids is a list of thing ids');
    }
    final ids = {...raw.cast<String>()}.toList();
    final client = await _signedIn();
    final fetched = <String>[];
    final failed = <Map<String, Object?>>[];
    try {
      for (final id in ids) {
        final reason = await _fetchOne(client, id);
        if (reason == null) {
          fetched.add(id);
        } else {
          failed.add({'id': id, 'reason': reason});
        }
      }
    } finally {
      // Kept or not, a fetch that started ends the way the user chose.
      if (!await _kept()) await _forget();
    }
    final forgotten = _client == null;
    return {'fetched': fetched, 'failed': failed, 'forgotten': forgotten};
  }

  /// `{}` -> `{forgotten: true}`.
  Future<Map<String, Object?>> forget(Map<String, Object?> _) async {
    await _forget();
    return {'forgotten': true};
  }

  /// `{}` -> `{signedIn, keep, region?}`, never the keys.
  Future<Map<String, Object?>> status(Map<String, Object?> _) async {
    final region = await _secrets.read(tuyaCloudRegionSecret);
    final id = await _secrets.read(tuyaCloudAccessIdSecret);
    final secret = await _secrets.read(tuyaCloudAccessSecretSecret);
    final signedIn =
        region != null &&
        (id?.isNotEmpty ?? false) &&
        (secret?.isNotEmpty ?? false);
    return {
      'signedIn': signedIn,
      'keep': signedIn && await _kept(),
      if (signedIn) 'region': region,
    };
  }

  /// Null when the key is stored, otherwise why not, in plain words.
  Future<String?> _fetchOne(TuyaCloudClient client, String id) async {
    final device = await _devices.get(id);
    if (device == null) return 'there is no thing $id';
    if (_registry[device.driverId]?.transport.type != TransportType.tuya) {
      return '${device.name} is not a Tuya or Wipro device';
    }
    final devId = _devIdOf(device);
    if (devId == null || !_devIdPattern.hasMatch(devId)) {
      return '${device.name} has no Tuya device id yet';
    }
    final Object? result;
    try {
      result = await client.get('/v1.0/devices/$devId');
    } on TuyaCloudException catch (e) {
      if (e.refusedSignIn) throw _cloudError(e);
      return e.message;
    }
    final key = result is Map ? result['local_key'] : null;
    if (key is! String || !_localKeyPattern.hasMatch(key)) {
      return 'the Tuya cloud has no local key for ${device.name}';
    }
    try {
      await _setSecret({'deviceId': id, 'key': 'localKey', 'value': key});
    } on ApiError catch (e) {
      return e.message;
    }
    return null;
  }

  Future<List<Map<String, Object?>>> _cloudDevices(
    TuyaCloudClient client,
  ) async {
    final out = <Map<String, Object?>>[];
    try {
      // The route the tinytuya wizard reads: every device of the app
      // accounts linked to the project, 50 at a time.
      String? lastRow;
      for (var page = 0; page < 40; page++) {
        final result = await client.get(
          '/v1.0/iot-01/associated-users/devices',
          query: {'size': '50', 'last_row_key': ?lastRow},
        );
        if (result is! Map) break;
        for (final d in result['devices'] as List? ?? const []) {
          if (d is Map) out.add(_withoutKey(d));
        }
        final next = result['last_row_key'];
        if (result['has_more'] != true || next is! String || next.isEmpty) {
          break;
        }
        lastRow = next;
      }
      return out;
    } on TuyaCloudException catch (e) {
      // An older project without that API lists by the user id instead.
      if (e.code != 1106 || client.uid == null) throw _cloudError(e);
    }
    try {
      final result = await client.get('/v1.0/users/${client.uid}/devices');
      for (final d in result is List ? result : const []) {
        if (d is Map) out.add(_withoutKey(d));
      }
      return out;
    } on TuyaCloudException catch (e) {
      throw _cloudError(e);
    }
  }

  /// A device row with its local key dropped: a list never carries one.
  static Map<String, Object?> _withoutKey(Map d) => {
    for (final e in d.entries)
      if (e.key != 'local_key') '${e.key}': e.value,
  };

  Future<TuyaCloudClient> _signedIn() async {
    final region = await _secrets.read(tuyaCloudRegionSecret);
    final id = await _secrets.read(tuyaCloudAccessIdSecret);
    final secret = await _secrets.read(tuyaCloudAccessSecretSecret);
    if (region == null ||
        id == null ||
        id.isEmpty ||
        secret == null ||
        secret.isEmpty ||
        !tuyaCloudRegions.containsKey(region)) {
      _client = null;
      throw ApiError(
        'needs_user',
        'Sign in to your Tuya cloud project first, with its Access ID and '
            'Access Secret',
      );
    }
    return _client ??= _newClient(region, id, secret);
  }

  TuyaCloudClient _newClient(String region, String id, String secret) =>
      TuyaCloudClient(
        base: _endpoint(region),
        accessId: id,
        accessSecret: secret,
        clock: _clock,
      );

  Future<bool> _kept() async =>
      await _secrets.read(tuyaCloudKeepSecret) == 'true';

  Future<void> _forget() async {
    _client?.close();
    _client = null;
    for (final key in _signInKeys) {
      await _secrets.delete(key);
    }
  }

  Future<List<Device>> _tuyaThings() async => [
    for (final d in await _devices.all())
      if (_registry[d.driverId]?.transport.type == TransportType.tuya) d,
  ];

  static String? _devIdOf(Device d) => switch (d.settings['devId']) {
    final String s when s.trim().isNotEmpty => s.trim(),
    _ => d.stableId,
  };

  static Device? _match(List<Device> things, String devId) => things
      .where((t) => _devIdOf(t)?.toLowerCase() == devId.toLowerCase())
      .firstOrNull;

  static ApiError _cloudError(TuyaCloudException e) => e.refusedSignIn
      ? ApiError(
          'invalid',
          'The Tuya cloud refused the sign-in: ${e.message}. Check the '
              'Access ID, the Access Secret and the data centre of the '
              'cloud project',
        )
      : ApiError('unavailable', e.message);
}
