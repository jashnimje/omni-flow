import 'dart:io';

import '../../api/api_error.dart';
import '../../api/command_args.dart';
import '../../api/engine_core.dart';
import '../../transports/udp_transport.dart' show TransportTimeoutException;
import '../../version.dart';
import '../media_backend.dart';
import 'plex_backend.dart';
import 'server_http.dart';

/// Where the user signs in to approve a link.
const plexAuthApp = 'https://app.plex.tv/auth';

final _controlChar = RegExp(r'[\x00-\x1f\x7f]');

/// One link waiting for the user to sign in.
class _Pin {
  _Pin(this.id, this.code, this.expires);

  final int id;
  final String code;
  final DateTime expires;
}

/// Links a Plex server device to the user's Plex account with a plex.tv
/// PIN, so no password passes through OmniFlow: `plex.link.start` asks
/// plex.tv for a code and gives the user a link to sign in and approve it,
/// and `plex.link.finish` collects the token plex.tv then issues and keeps
/// it as the device's `token` secret. That token is all that is kept.
///
/// The PIN is made `strong` (a long code that cannot be guessed), so it is
/// approved at the Plex sign-in page the link opens, with the code in the
/// link, rather than typed into plex.tv/link, which takes only short codes.
/// The flow is the one Plex documents in "Authenticating with Plex"
/// (forums.plex.tv, Plex developer guide).
class PlexLinkCommands {
  PlexLinkCommands(
    this._core, {
    Uri? plexTv,
    this.timeout = const Duration(seconds: 10),
  }) : plexTv = plexTv ?? Uri.parse('https://plex.tv');

  final EngineCore _core;

  /// The plex.tv API. A test passes a loopback fake.
  final Uri plexTv;
  final Duration timeout;

  /// Each device's link in progress. Kept in memory only: an engine that
  /// restarts starts the link again.
  final _pending = <String, _Pin>{};

  Map<String, CommandHandler> get commands => {
    'plex.link.start': start,
    'plex.link.finish': finish,
  };

  /// `{id}`: `{id, code, linkUrl, expires}`. The user opens `linkUrl`, signs
  /// in to Plex and approves OmniFlow, then [finish] runs.
  Future<Map<String, Object?>> start(Map<String, Object?> args) async {
    final target = await _plexTarget(args);
    final clientId = await mediaClientId(_core.secrets);
    final reply = await _call('POST', '/api/v2/pins', {
      'strong': 'true',
    }, clientId);
    final pin = reply.object;
    final pinId = whole(pin['id']);
    final code = textOf(pin['code']);
    if (pinId == null || code == null || _controlChar.hasMatch(code)) {
      throw ApiError('unavailable', 'plex.tv did not give a link code');
    }
    final expires =
        DateTime.tryParse('${pin['expiresAt']}')?.toUtc() ??
        DateTime.now().toUtc().add(
          Duration(seconds: whole(pin['expiresIn']) ?? 900),
        );
    _pending[target.id] = _Pin(pinId, code, expires);
    final fragment = [
      'clientID=${Uri.encodeQueryComponent(clientId)}',
      'code=${Uri.encodeQueryComponent(code)}',
      '${Uri.encodeQueryComponent('context[device][product]')}=OmniFlow',
    ].join('&');
    return {
      'id': target.id,
      'code': code,
      'linkUrl': '$plexAuthApp#?$fragment',
      'expires': expires.toIso8601String(),
    };
  }

  /// `{id}`: `{id, linked: true}` once the user approved the link, and the
  /// token is stored. Before that it answers `needs_user`, so a caller asks
  /// again after the user signs in.
  Future<Map<String, Object?>> finish(Map<String, Object?> args) async {
    final target = await _plexTarget(args);
    final pin =
        _pending[target.id] ??
        (throw ApiError(
          'invalid',
          'no Plex link is waiting for ${target.name}. Start one first',
        ));
    if (DateTime.now().toUtc().isAfter(pin.expires)) {
      _pending.remove(target.id);
      throw ApiError('timeout', 'the Plex link code expired. Start again');
    }
    final clientId = await mediaClientId(_core.secrets);
    final reply = await _call(
      'GET',
      '/api/v2/pins/${pin.id}',
      {'code': pin.code},
      clientId,
      okOnly: false,
    );
    if (reply.status == 404) {
      _pending.remove(target.id);
      throw ApiError('timeout', 'the Plex link code expired. Start again');
    }
    if (reply.status >= 300) {
      throw ApiError('unavailable', 'plex.tv answered HTTP ${reply.status}');
    }
    final token = textOf(reply.object['authToken']);
    if (token == null) {
      throw ApiError(
        'needs_user',
        'open the link, sign in to Plex and allow OmniFlow, then finish '
            'again',
      );
    }
    if (_controlChar.hasMatch(token) || token.length > 512) {
      throw ApiError('unavailable', 'plex.tv gave a token OmniFlow cannot use');
    }
    await target.storeSecret(plexTokenSecret, token);
    _pending.remove(target.id);
    return {'id': target.id, 'linked': true};
  }

  Future<MediaTarget> _plexTarget(Map<String, Object?> args) async {
    final device = await _core.device(stringArg(args, 'id'));
    final manifest =
        _core.registry[device.driverId] ??
        (throw ApiError('not_found', 'no driver ${device.driverId}'));
    final target = MediaTarget(device, manifest, _core.secrets);
    if (!PlexBackend().serves(manifest)) {
      throw ApiError('invalid', '${target.name} is not a Plex server');
    }
    return target;
  }

  Future<ServerReply> _call(
    String method,
    String path,
    Map<String, String> query,
    String clientId, {
    bool okOnly = true,
  }) async {
    final uri = plexTv.replace(path: path, queryParameters: query);
    try {
      return await serverRequest(
        method,
        uri,
        who: 'plex.tv',
        headers: {
          'Accept': 'application/json',
          'X-Plex-Product': 'OmniFlow',
          'X-Plex-Version': omniflowEngineVersion,
          'X-Plex-Device-Name': 'OmniFlow',
          'X-Plex-Client-Identifier': clientId,
        },
        timeout: timeout,
        okOnly: okOnly,
      );
    } on MediaFailedException catch (e) {
      throw ApiError('unavailable', e.message);
    } on TransportTimeoutException {
      throw ApiError('timeout', 'plex.tv did not answer');
    } on SocketException catch (e) {
      throw ApiError(
        'timeout',
        'plex.tv could not be reached (${e.osError?.message ?? e.message})',
      );
    }
  }
}
