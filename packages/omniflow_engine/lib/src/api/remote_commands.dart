import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'api_error.dart';
import 'command_args.dart';
import 'engine_core.dart';
import 'remote_pairing.dart';
import 'tv_commands.dart';
import '../devices/adb/tv_keys.dart';
import '../devices/adb/wake_on_lan.dart';
import '../devices/atv/atv_channel.dart';
import '../devices/channels.dart';
import '../devices/device.dart';
import '../devices/tv/webos_protocol.dart';
import '../devices/xml_reply.dart';
import '../manifest/capability.dart';
import '../manifest/driver_manifest.dart';
import '../transports/udp_transport.dart' show TransportTimeoutException;

/// The TV families one remote drives.
enum RemoteKind {
  /// The Android TV Remote protocol v2, paired with the code on screen.
  androidTv,

  /// An Android TV over ADB, with the v2 remote as a second route when it
  /// has been paired too.
  adb,
  webos,
  tizen,
  roku,

  /// Any other device whose driver has a `remote`, key or `type_text`
  /// capability (Kodi).
  other;

  static RemoteKind? of(DriverManifest manifest) {
    final t = manifest.transport;
    if (t.type == TransportType.atvremote) return androidTv;
    if (t.type == TransportType.adb) {
      return manifest.category == 'phone' ? null : adb;
    }
    if (t.type == TransportType.websocket) {
      return switch (t.options['protocol']) {
        'webos' => webos,
        'tizen' => tizen,
        _ => null,
      };
    }
    if (manifest.id == 'roku_ecp') return roku;
    if (manifest.capabilities.any(
      (c) =>
          c.id == 'remote' ||
          c.id == 'type_text' ||
          c.type == CapabilityType.dpadRemote,
    )) {
      return other;
    }
    return null;
  }
}

/// The remote keys every TV family is asked by. Each family maps the ones
/// it has; [RemoteCommands.info] lists them per TV.
const remoteKeys = [
  'up',
  'down',
  'left',
  'right',
  'ok',
  'back',
  'home',
  'menu',
  'info',
  'guide',
  'exit',
  'power',
  'volume_up',
  'volume_down',
  'mute',
  'channel_up',
  'channel_down',
  'play_pause',
  'play',
  'pause',
  'stop',
  'next',
  'previous',
  'rewind',
  'fast_forward',
  'red',
  'green',
  'yellow',
  'blue',
  '0',
  '1',
  '2',
  '3',
  '4',
  '5',
  '6',
  '7',
  '8',
  '9',
  'tv_input',
  'hdmi1',
  'hdmi2',
  'hdmi3',
  'hdmi4',
  'search',
  'settings',
]; // dart format off

final _webOsButtons = {
  'up': 'UP', 'down': 'DOWN', 'left': 'LEFT', 'right': 'RIGHT',
  'ok': 'ENTER', 'back': 'BACK', 'home': 'HOME', 'menu': 'MENU',
  'info': 'INFO', 'guide': 'GUIDE', 'exit': 'EXIT', 'red': 'RED',
  'green': 'GREEN', 'yellow': 'YELLOW', 'blue': 'BLUE',
  'volume_up': 'VOLUMEUP', 'volume_down': 'VOLUMEDOWN', 'mute': 'MUTE',
  'channel_up': 'CHANNELUP', 'channel_down': 'CHANNELDOWN',
  'play': 'PLAY', 'pause': 'PAUSE', 'play_pause': 'PLAY', 'stop': 'STOP',
  'rewind': 'REWIND', 'fast_forward': 'FASTFORWARD', 'settings': 'MENU',
  for (var d = 0; d <= 9; d++) '$d': '$d',
}; // dart format off

final _tizenKeys = {
  'up': 'KEY_UP', 'down': 'KEY_DOWN', 'left': 'KEY_LEFT',
  'right': 'KEY_RIGHT', 'ok': 'KEY_ENTER', 'back': 'KEY_RETURN',
  'home': 'KEY_HOME', 'menu': 'KEY_MENU', 'info': 'KEY_INFO',
  'guide': 'KEY_GUIDE', 'exit': 'KEY_EXIT', 'power': 'KEY_POWER',
  'volume_up': 'KEY_VOLUP', 'volume_down': 'KEY_VOLDOWN',
  'mute': 'KEY_MUTE', 'channel_up': 'KEY_CHUP', 'channel_down': 'KEY_CHDOWN',
  'play': 'KEY_PLAY', 'pause': 'KEY_PAUSE', 'play_pause': 'KEY_PLAY',
  'stop': 'KEY_STOP', 'rewind': 'KEY_REWIND', 'fast_forward': 'KEY_FF',
  'red': 'KEY_RED', 'green': 'KEY_GREEN', 'yellow': 'KEY_YELLOW',
  'blue': 'KEY_CYAN', 'tv_input': 'KEY_SOURCE', 'hdmi1': 'KEY_HDMI1',
  'hdmi2': 'KEY_HDMI2', 'hdmi3': 'KEY_HDMI3', 'hdmi4': 'KEY_HDMI4',
  'settings': 'KEY_TOOLS',
  for (var d = 0; d <= 9; d++) '$d': 'KEY_$d',
}; // dart format off

const _rokuKeys = {
  'up': 'Up', 'down': 'Down', 'left': 'Left', 'right': 'Right',
  'ok': 'Select', 'back': 'Back', 'home': 'Home', 'info': 'Info',
  'power': 'Power', 'volume_up': 'VolumeUp', 'volume_down': 'VolumeDown',
  'mute': 'VolumeMute', 'channel_up': 'ChannelUp',
  'channel_down': 'ChannelDown', 'play_pause': 'Play', 'play': 'Play',
  'pause': 'Play', 'rewind': 'Rev', 'fast_forward': 'Fwd',
  'previous': 'InstantReplay', 'search': 'Search', 'tv_input': 'InputTuner',
  'hdmi1': 'InputHDMI1', 'hdmi2': 'InputHDMI2', 'hdmi3': 'InputHDMI3',
  'hdmi4': 'InputHDMI4',
}; // dart format off

const _staticInputs = ['hdmi1', 'hdmi2', 'hdmi3', 'hdmi4'];
const remoteMaxText = 1000;
final _controlChars = RegExp(r'[\x00-\x08\x0b-\x1f\x7f]');
final _printableAscii = RegExp(r'^[ -~]+$');
final _appId = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$');
final _inputId = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._:-]{0,63}$');

/// The `remote.*` commands: one remote for every TV, whatever it speaks.
/// Keys, typing any text, apps, inputs, power and state go to the route
/// the TV has: the Android TV remote when paired (no developer mode),
/// else ADB, LG webOS, Samsung Tizen, Roku ECP, or a driver's own remote
/// capabilities.
class RemoteCommands {
  RemoteCommands(
    this._core,
    this._tv, {
    HttpClient Function()? http,
    WakeOnLanSender? wake,
    this.helperText,
  }) : _http = http ?? HttpClient.new,
       _wake = wake ?? broadcastWakeOnLan;

  final EngineCore _core;
  final TvCommands _tv;
  final HttpClient Function() _http;
  final WakeOnLanSender _wake;

  /// Types non-English text over ADB through OmniFlow's own keyboard on
  /// the TV, when the helper app is there. Null where it is not wired.
  final Future<void> Function(String id, String text)? helperText;

  /// Apps each Android TV over the remote was seen in front of, newest
  /// first, since the protocol lists none.
  final _seenApps = <String, List<String>>{};

  Map<String, CommandHandler> get commands => {
    'remote.info': info,
    'remote.key': key,
    'remote.text': text,
    'remote.apps': apps,
    'remote.launch': launch,
    'remote.inputs': inputs,
    'remote.input': input,
    'remote.power': power,
    'remote.state': state,
    'remote.pair': (args) => pairRemoteRoute(_core, args),
  };

  /// Notes the app a TV reports, for [apps] on the remote route.
  void sawApp(String deviceId, Object? app) {
    if (app is! String || app.isEmpty) return;
    final list = _seenApps.putIfAbsent(deviceId, () => [])
      ..remove(app)
      ..insert(0, app);
    if (list.length > 30) list.removeLast();
  }

  Future<_Remote> _remote(Map<String, Object?> args) async {
    final device = await _core.device(stringArg(args, 'id'));
    final manifest =
        _core.registry[device.driverId] ??
        (throw ApiError('not_found', 'no driver ${device.driverId}'));
    final kind =
        RemoteKind.of(manifest) ??
        (throw ApiError('invalid', '${device.id} has no remote to drive'));
    final paired =
        (kind == RemoteKind.androidTv || kind == RemoteKind.adb) &&
        await _core.atv.isPaired(device, manifest);
    return _Remote(
      device,
      manifest,
      kind,
      remotePaired: paired,
      allowPairing: args['allowPairing'] != false,
    );
  }

  Future<T> _guard<T>(_Remote r, Future<T> Function() work) async {
    try {
      return await work();
    } on PairingRequiredException catch (e) {
      throw ApiError('needs_user', e.message);
    } on TransportTimeoutException {
      throw ApiError('timeout', '${r.name} did not answer');
    } on SocketException catch (e) {
      throw ApiError(
        'timeout',
        '${r.name} could not be reached (${e.osError?.message ?? e.message})',
      );
    } on ArgumentError catch (e) {
      throw ApiError('invalid', '${e.message}');
    } on CommandFailedException catch (e) {
      throw ApiError('unavailable', e.message);
    }
  }

  /// `{id}`: what this TV's remote can do, and which route it takes.
  Future<Map<String, Object?>> info(Map<String, Object?> args) async {
    final r = await _remote(args);
    final keys = switch (r.kind) {
      RemoteKind.androidTv || RemoteKind.adb => [
        for (final k in remoteKeys)
          if (tvKeyCodes.containsKey(k) ||
              k == 'tv_input' ||
              k == 'exit' ||
              k == 'ok')
            k,
      ],
      RemoteKind.webos => [...remoteKeys.where(_webOsButtons.containsKey), 'power'],
      RemoteKind.tizen => [...remoteKeys.where(_tizenKeys.containsKey)],
      RemoteKind.roku => [...remoteKeys.where(_rokuKeys.containsKey)],
      RemoteKind.other => [..._otherKeys(r.manifest)],
    };
    return {
      'id': r.device.id,
      'kind': r.kind.name,
      'route': r.route,
      // The Android TV remote can be paired as well as ADB, so the remote
      // works when developer mode is off and types any language.
      'remotePairable': r.kind == RemoteKind.adb && !r.remotePaired,
      'keys': keys,
      'text': r.kind != RemoteKind.other || _hasCapability(r, 'type_text'),
      'anyLanguage':
          r.kind != RemoteKind.adb || r.remotePaired || helperText != null,
      'apps': r.kind != RemoteKind.other,
      'inputs': r.kind != RemoteKind.other,
      'powerOn':
          r.kind == RemoteKind.roku ||
          r.kind == RemoteKind.adb ||
          _mac(r.device) != null,
    };
  }

  static bool _hasCapability(_Remote r, String id) =>
      r.manifest.capability(id) != null;

  Iterable<String> _otherKeys(DriverManifest m) sync* {
    if (m.capability('remote') != null) {
      yield* ['up', 'down', 'left', 'right', 'ok', 'back', 'home'];
    }
    for (final k in remoteKeys) {
      if (m.capability(k) != null && !['up', 'down'].contains(k)) yield k;
    }
  }

  /// `{id, key, longPress?}`: one key from [remoteKeys] (or the Android TV
  /// key catalog on an Android TV).
  Future<Map<String, Object?>> key(Map<String, Object?> args) async {
    final r = await _remote(args);
    final key = stringArg(args, 'key');
    final longPress = args['longPress'] == true;
    await _guard(r, () async {
      switch (r.kind) {
        case RemoteKind.androidTv:
          await _send(r, {'op': 'key', 'key': key, 'longPress': longPress});
        case RemoteKind.adb:
          if (r.remotePaired && key != 'wakeup') {
            final remote = await _core.atv.remoteFor(r.device, r.manifest);
            remote.key(atvKeycode(key), longPress: longPress);
          } else {
            await _tv.commands['tv.key']!({
              'id': r.device.id,
              'key': key,
              'longPress': longPress,
              'allowPairing': r.allowPairing,
            });
          }
        case RemoteKind.webos:
          if (key == 'power') {
            await _send(r, {'uri': 'ssap://system/turnOff'});
          } else {
            await _send(r, {'button': _mapped(_webOsButtons, key, r)});
          }
        case RemoteKind.tizen:
          await _send(r, {'key': _mapped(_tizenKeys, key, r)});
        case RemoteKind.roku:
          await _roku(r, 'POST', '/keypress/${_mapped(_rokuKeys, key, r)}');
        case RemoteKind.other:
          await _otherKey(r, key);
      }
    });
    return {'id': r.device.id, 'key': key, 'route': r.route};
  }

  String _mapped(Map<String, String> map, String key, _Remote r) =>
      map[key] ??
      (throw ApiError('invalid', '${r.name} has no $key key'));

  Future<void> _otherKey(_Remote r, String key) async {
    const dpad = {'up', 'down', 'left', 'right', 'ok', 'back', 'home'};
    if (dpad.contains(key) && r.manifest.capability('remote') != null) {
      await _core.devices.invoke(r.device.id, 'remote', {'value': key});
      return;
    }
    if (r.manifest.capability(key) != null) {
      await _core.devices.invoke(r.device.id, key, const {});
      return;
    }
    throw ApiError('invalid', '${r.name} has no $key key');
  }

  /// `{id, text, enter?}`: types [text], in any language, into the field
  /// in focus, and presses Enter after it when asked.
  Future<Map<String, Object?>> text(Map<String, Object?> args) async {
    final r = await _remote(args);
    final text = args['text'];
    if (text is! String ||
        text.isEmpty ||
        text.length > remoteMaxText ||
        _controlChars.hasMatch(text)) {
      throw ApiError(
        'invalid',
        'text is 1 to $remoteMaxText characters with no control characters',
      );
    }
    final enter = args['enter'] == true;
    var route = r.route;
    await _guard(r, () async {
      switch (r.kind) {
        case RemoteKind.androidTv:
          await _send(r, {'op': 'text', 'text': text});
          if (enter) await _send(r, {'op': 'key', 'key': 'enter'});
        case RemoteKind.adb:
          if (r.remotePaired) {
            final remote = await _core.atv.remoteFor(r.device, r.manifest);
            remote.text(text);
            if (enter) remote.key(tvKeyCodes['enter']!);
          } else if (_printableAscii.hasMatch(text)) {
            await _tv.commands['tv.text']!({
              'id': r.device.id,
              'text': text,
              'allowPairing': r.allowPairing,
            });
            if (enter) await _tvKey(r, 'enter');
          } else if (helperText != null) {
            route = 'adb_keyboard';
            await helperText!(r.device.id, text);
            if (enter) await _tvKey(r, 'enter');
          } else {
            throw ApiError(
              'invalid',
              'ADB types only English letters, digits and signs. Pair '
                  '${r.name} with the code on screen, or install the '
                  'OmniFlow helper, to type any language',
            );
          }
        case RemoteKind.webos:
          await _send(r, {
            'uri': webOsInsertText,
            'payload': {'text': text, 'replace': 0},
          });
          if (enter) {
            await _send(r, {'uri': 'ssap://com.webos.service.ime/sendEnterKey'});
          }
        case RemoteKind.tizen:
          await _send(r, {'text': text});
          if (enter) await _send(r, {'key': 'KEY_ENTER'});
        case RemoteKind.roku:
          // ECP types one character at a time as `Lit_`, UTF-8 encoded.
          for (final ch in text.runes) {
            await _roku(
              r,
              'POST',
              '/keypress/Lit_${Uri.encodeComponent(String.fromCharCode(ch))}',
            );
          }
          if (enter) await _roku(r, 'POST', '/keypress/Enter');
        case RemoteKind.other:
          if (r.manifest.capability('type_text') == null) {
            throw ApiError('invalid', '${r.name} cannot type text');
          }
          await _core.devices.invoke(r.device.id, 'type_text', {'text': text});
      }
    });
    return {'id': r.device.id, 'typed': text.runes.length, 'route': route};
  }

  Future<void> _tvKey(_Remote r, String key) => _tv.commands['tv.key']!({
    'id': r.device.id,
    'key': key,
    'allowPairing': r.allowPairing,
  });

  /// `{id}`: `{id, apps: [{id, name}]}`.
  Future<Map<String, Object?>> apps(Map<String, Object?> args) async {
    final r = await _remote(args);
    final apps = await _guard(r, () async {
      switch (r.kind) {
        case RemoteKind.androidTv:
          final now = r.device.state['app'];
          sawApp(r.device.id, now);
          return [
            for (final p in _seenApps[r.device.id] ?? const <String>[])
              {'id': p, 'name': p},
          ];
        case RemoteKind.adb:
          final result = await _tv.commands['tv.apps']!({
            'id': r.device.id,
            'launchableOnly': true,
            'filter': 'all',
            'allowPairing': r.allowPairing,
          });
          return [
            for (final a in result['apps'] as List? ?? const [])
              if (a is Map)
                {'id': a['package'], 'name': a['label'] ?? a['package']},
          ];
        case RemoteKind.webos:
          final reply = await _send(r, {
            'uri': 'ssap://com.webos.applicationManager/listLaunchPoints',
          });
          return [
            for (final p in reply['launchPoints'] as List? ?? const [])
              if (p is Map && p['id'] is String)
                {'id': p['id'], 'name': '${p['title'] ?? p['id']}'},
          ];
        case RemoteKind.tizen:
          final reply = await _send(r, {'apps': true});
          return [
            for (final a in reply['apps'] as List? ?? const [])
              if (a is Map) Map<String, Object?>.from(a),
          ];
        case RemoteKind.roku:
          return parseRokuApps(await _roku(r, 'GET', '/query/apps'));
        case RemoteKind.other:
          throw ApiError('invalid', '${r.name} has no app list');
      }
    });
    return {'id': r.device.id, 'apps': apps};
  }

  /// `{id, app}` opens an app by the id [apps] gave, or `{id, link}` opens
  /// a link on an Android TV.
  Future<Map<String, Object?>> launch(Map<String, Object?> args) async {
    final r = await _remote(args);
    final app = optStringArg(args, 'app');
    final link = optStringArg(args, 'link');
    if ((app == null) == (link == null)) {
      throw ApiError('invalid', 'give an app or a link');
    }
    if (app != null && !_appId.hasMatch(app)) {
      throw ApiError('invalid', 'an app id is letters, digits and ._-');
    }
    await _guard(r, () async {
      if (link != null) {
        if (r.kind == RemoteKind.androidTv) {
          await _send(r, {'op': 'link', 'link': link});
        } else if (r.kind == RemoteKind.adb && r.remotePaired) {
          (await _core.atv.remoteFor(r.device, r.manifest)).link(link);
        } else if (r.kind == RemoteKind.adb) {
          await _core.devices.invoke(r.device.id, 'open_url', {'url': link});
        } else {
          throw ApiError('invalid', '${r.name} cannot open a link');
        }
        return;
      }
      switch (r.kind) {
        case RemoteKind.androidTv:
          await _send(r, {'op': 'launch', 'package': app});
        case RemoteKind.adb:
          await _tv.commands['tv.app']!({
            'id': r.device.id,
            'package': app,
            'action': 'open',
            'allowPairing': r.allowPairing,
          });
        case RemoteKind.webos:
          await _send(r, {
            'uri': webOsLaunch,
            'payload': {'id': app},
          });
        case RemoteKind.tizen:
          await _send(r, {'launch': app, 'actionType': 'DEEP_LINK'});
        case RemoteKind.roku:
          if (!RegExp(r'^[A-Za-z0-9_.-]{1,64}$').hasMatch(app!)) {
            throw ApiError('invalid', 'a Roku app id is letters and digits');
          }
          await _roku(r, 'POST', '/launch/$app');
        case RemoteKind.other:
          throw ApiError('invalid', '${r.name} has no apps to open');
      }
    });
    return {'id': r.device.id, 'app': ?app, 'link': ?link};
  }

  /// `{id}`: `{id, inputs: [{id, name, connected?}]}`.
  Future<Map<String, Object?>> inputs(Map<String, Object?> args) async {
    final r = await _remote(args);
    final list = await _guard(r, () async {
      if (r.kind == RemoteKind.webos) {
        final reply = await _send(r, {'uri': 'ssap://tv/getExternalInputList'});
        return [
          for (final d in reply['devices'] as List? ?? const [])
            if (d is Map && d['id'] is String)
              {
                'id': d['id'],
                'name': '${d['label'] ?? d['id']}',
                'connected': ?d['connected'],
              },
        ];
      }
      if (r.kind == RemoteKind.other) {
        throw ApiError('invalid', '${r.name} has no inputs');
      }
      return [
        for (final (i, id) in _staticInputs.indexed)
          {'id': id, 'name': 'HDMI ${i + 1}'},
        if (r.kind == RemoteKind.tizen || r.kind == RemoteKind.roku)
          {'id': 'tv_input', 'name': 'TV'},
      ];
    });
    return {'id': r.device.id, 'inputs': list};
  }

  /// `{id, input}`: switches to an input [inputs] listed.
  Future<Map<String, Object?>> input(Map<String, Object?> args) async {
    final r = await _remote(args);
    final input = stringArg(args, 'input');
    if (!_inputId.hasMatch(input)) {
      throw ApiError('invalid', 'an input id is letters, digits and ._:-');
    }
    if (r.kind == RemoteKind.webos) {
      await _guard(
        r,
        () => _send(r, {
          'uri': 'ssap://tv/switchInput',
          'payload': {'inputId': input},
        }),
      );
      return {'id': r.device.id, 'input': input};
    }
    if (!_staticInputs.contains(input) && input != 'tv_input') {
      throw ApiError('invalid', '$input is not one of ${r.name}\'s inputs');
    }
    return key({...args, 'key': input});
  }

  /// `{id, on}`: turns the TV on (a key, or Wake-on-LAN to the MAC it
  /// gave at pairing or the one set) or off.
  Future<Map<String, Object?>> power(Map<String, Object?> args) async {
    final r = await _remote(args);
    final on = args['on'];
    if (on is! bool) throw ApiError('invalid', 'on is true or false');
    var how = 'key';
    await _guard(r, () async {
      switch (r.kind) {
        case RemoteKind.roku:
          await _roku(r, 'POST', '/keypress/${on ? 'PowerOn' : 'PowerOff'}');
        case RemoteKind.adb:
          await _tvKey(r, on ? 'wakeup' : 'sleep');
        case RemoteKind.androidTv:
          final now = await _reachableState(r);
          if (now == null) {
            if (!on) return;
            how = 'wake_on_lan';
            await _wakeOnLan(r);
          } else if ((now['power'] == 'on') != on) {
            await _send(r, {'op': 'key', 'key': 'power'});
          }
        case RemoteKind.webos:
          if (on) {
            how = 'wake_on_lan';
            await _wakeOnLan(r);
          } else {
            await _send(r, {'uri': 'ssap://system/turnOff'});
          }
        case RemoteKind.tizen:
          final info = await _tizenInfo(r);
          final isOn = info?['PowerState'] == 'on';
          if (on && info == null) {
            how = 'wake_on_lan';
            await _wakeOnLan(r);
          } else if (isOn != on) {
            await _send(r, {'key': 'KEY_POWER'});
          }
        case RemoteKind.other:
          if (r.manifest.capability('power') == null) {
            throw ApiError('invalid', '${r.name} has no power control');
          }
          await _core.devices.invoke(r.device.id, 'power', {'value': on});
      }
    });
    return {'id': r.device.id, 'on': on, 'how': how};
  }

  Future<Map<String, Object?>?> _reachableState(_Remote r) async {
    try {
      return await _send(r, {'op': 'state'});
    } on TransportTimeoutException {
      return null;
    } on SocketException {
      return null;
    }
  }

  Future<void> _wakeOnLan(_Remote r) async {
    final mac = _mac(r.device);
    if (mac == null) {
      throw ApiError(
        'invalid',
        '${r.name} is asleep and OmniFlow does not know its MAC address. '
            'Set it with omni thing configure ${r.device.id} mac=...',
      );
    }
    await _wake(wakeOnLanPacketFor(mac));
  }

  static String? _mac(Device d) {
    final mac = d.settings['mac'];
    return mac is String && macPattern.hasMatch(mac) ? mac : null;
  }

  /// `{id}`: `{id, kind, power?, app?, volume?, muted?, input?}`.
  Future<Map<String, Object?>> state(Map<String, Object?> args) async {
    final r = await _remote(args);
    final now = await _guard(r, () async {
      switch (r.kind) {
        case RemoteKind.androidTv:
          final s = await _send(r, {'op': 'state'});
          sawApp(r.device.id, s['app']);
          return {
            for (final k in ['power', 'app', 'volume', 'muted'])
              if (s[k] != null) k: s[k],
          };
        case RemoteKind.adb:
          final s = await _tv.commands['tv.state']!({
            'id': r.device.id,
            'allowPairing': r.allowPairing,
          });
          return {
            for (final k in ['power', 'app', 'volume', 'muted', 'playing'])
              if (s[k] != null) k: s[k],
          };
        case RemoteKind.webos:
          final volume = await _send(r, {'uri': webOsGetVolume});
          final app = await _send(r, {
            'uri': 'ssap://com.webos.applicationManager/getForegroundAppInfo',
          });
          Map<String, Object?> powerState = const {};
          try {
            powerState = await _send(r, {
              'uri': 'ssap://com.webos.service.tvpower/power/getPowerState',
            });
          } on CommandFailedException {
            // Older webOS has no power state request: answering means on.
          }
          final screen = powerState['state'];
          return {
            'power': screen == null || screen == 'Active' ? 'on' : 'asleep',
            'app': ?app['appId'],
            'volume': ?volume['volume'],
            'muted': ?volume['muted'],
          };
        case RemoteKind.tizen:
          final info = await _tizenInfo(r);
          return {
            'power': info == null
                ? 'off'
                : info['PowerState'] == 'on' || info['PowerState'] == null
                ? 'on'
                : 'asleep',
          };
        case RemoteKind.roku:
          final info = flattenXml(await _roku(r, 'GET', '/query/device-info'));
          final active = flattenXml(await _roku(r, 'GET', '/query/active-app'));
          final mode = info?['power_mode'];
          return {
            'power': mode == 'PowerOn' || mode == null ? 'on' : 'asleep',
            'app': ?active?['app'],
          };
        case RemoteKind.other:
          return Map<String, Object?>.from(r.device.state);
      }
    });
    return {'id': r.device.id, 'kind': r.kind.name, ...now};
  }

  Future<Map<String, Object?>> _send(_Remote r, Map<String, Object?> command) async {
    final reply = await _core.devices.sendCommand(r.device.id, command);
    return reply.json ?? const {};
  }

  /// Samsung's device info on 8001, which says whether the TV is on and
  /// gives its Wi-Fi MAC. Null when the TV does not answer.
  Future<Map<String, Object?>?> _tizenInfo(_Remote r) async {
    try {
      final body = await _get(
        Uri(scheme: 'http', host: r.device.host, port: 8001, path: '/api/v2/'),
      );
      final json = jsonDecode(body);
      final device = json is Map ? json['device'] : null;
      return device is Map ? Map<String, Object?>.from(device) : null;
    } on TransportTimeoutException {
      return null;
    } on SocketException {
      return null;
    } on FormatException {
      return null;
    }
  }

  Future<String> _roku(_Remote r, String method, String path) async {
    final uri = Uri.parse(
      'http://${r.device.host}:${r.device.port ?? r.manifest.transport.port ?? 8060}$path',
    );
    if (method == 'GET') return _get(uri);
    final client = _http()..connectionTimeout = const Duration(seconds: 3);
    try {
      final request = await client.openUrl(method, uri);
      request.followRedirects = false;
      final response = await request.close().timeout(
        const Duration(seconds: 5),
      );
      await response.drain<void>();
      if (response.statusCode >= 400) {
        throw CommandFailedException(
          '${r.name} answered HTTP ${response.statusCode}. Allow control by '
          'mobile apps in its network settings',
        );
      }
      return '';
    } on TimeoutException {
      throw TransportTimeoutException('${r.name} did not answer');
    } finally {
      client.close(force: true);
    }
  }

  Future<String> _get(Uri uri) async {
    final client = _http()..connectionTimeout = const Duration(seconds: 3);
    try {
      final request = await client.getUrl(uri);
      request.followRedirects = false;
      final response = await request.close().timeout(
        const Duration(seconds: 5),
      );
      final body = await utf8.decoder.bind(response).join();
      if (response.statusCode >= 400) {
        throw CommandFailedException('${uri.host} answered HTTP ${response.statusCode}');
      }
      return body;
    } on TimeoutException {
      throw TransportTimeoutException('${uri.host} did not answer');
    } finally {
      client.close(force: true);
    }
  }

  /// Learns a TV's MAC address after pairing so it can be woken over the
  /// network: Samsung gives it in its device info. Best effort: a TV that
  /// does not say keeps the setting empty for the user to fill.
  Future<String?> learnMac(Device device, DriverManifest manifest) async {
    if (_mac(device) != null) return null;
    final kind = RemoteKind.of(manifest);
    String? mac;
    try {
      if (kind == RemoteKind.tizen) {
        final info = await _tizenInfo(
          _Remote(device, manifest, kind!, remotePaired: false),
        );
        mac = info?['wifiMac'] as String?;
      } else if (kind == RemoteKind.webos) {
        final reply = await _core.devices.sendCommand(device.id, {
          'uri': 'ssap://com.webos.service.connectionmanager/getinfo',
        });
        final json = reply.json ?? const {};
        for (final k in ['wifiInfo', 'wiredInfo']) {
          final m = json[k];
          if (m is Map && m['macAddress'] is String) {
            mac = m['macAddress'] as String;
            break;
          }
        }
      }
    } on Exception {
      return null;
    }
    if (mac == null || !macPattern.hasMatch(mac)) return null;
    final found = mac.toLowerCase();
    await _core.devices.updateDevice(
      device.id,
      (d) => d.copyWith(settings: {...d.settings, 'mac': found}),
    );
    return found;
  }
}

/// The apps in a Roku `/query/apps` reply.
List<Map<String, Object?>> parseRokuApps(String xml) => [
  for (final m in RegExp(
    r'<app\s+id="([^"]+)"[^>]*>([^<]*)</app>',
  ).allMatches(xml))
    {'id': m[1], 'name': _unescape(m[2]!.trim())},
];

String _unescape(String s) => s
    .replaceAll('&amp;', '&')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&apos;', "'");

class _Remote {
  _Remote(
    this.device,
    this.manifest,
    this.kind, {
    required this.remotePaired,
    this.allowPairing = true,
  });

  final Device device;
  final DriverManifest manifest;
  final RemoteKind kind;
  final bool remotePaired;
  final bool allowPairing;

  String get name => device.name.isEmpty ? device.id : device.name;

  /// Which way commands go: `remote` (Android TV remote protocol), `adb`,
  /// `webos`, `tizen`, `roku` or `device`.
  String get route => switch (kind) {
    RemoteKind.androidTv => 'remote',
    RemoteKind.adb => remotePaired ? 'remote' : 'adb',
    RemoteKind.webos => 'webos',
    RemoteKind.tizen => 'tizen',
    RemoteKind.roku => 'roku',
    RemoteKind.other => 'device',
  };
}
