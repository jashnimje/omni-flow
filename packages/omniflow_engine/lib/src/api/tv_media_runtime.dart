import 'dart:async';
import 'dart:io';

import 'command_args.dart';
import 'engine_core.dart';
import 'remote_commands.dart';
import 'tv_commands.dart';
import 'tv_pointer_commands.dart';
import '../devices/atv/atv_channel.dart';
import '../devices/channels.dart';
import '../devices/device.dart';
import '../devices/esphome/esphome_channel.dart';
import '../devices/esphome/esphome_commands.dart';
import '../devices/mirror/mirror_commands.dart';
import '../devices/tuya_cloud/tuya_cloud_commands.dart';
import '../devices/wled/wled_commands.dart';
import '../ir/ir_commands.dart';
import '../ir/ir_runtime.dart';
import '../lights/light_effects.dart';
import '../lights/light_fade.dart';
import '../lights/light_rig.dart';
import '../lights/music_sync.dart';
import '../manifest/driver_manifest.dart';
import '../media/cast/cast_backend.dart';
import '../media/lan_media_server.dart';
import '../media/media_backend.dart' show MediaHost;
import '../media/media_commands.dart';
import '../media/servers/jellyfin_backend.dart';
import '../media/servers/kodi_backend.dart';
import '../media/servers/plex_backend.dart';
import '../media/servers/plex_link.dart';
import '../media/sonos/sonos_backend.dart';
import '../media/sonos/sonos_commands.dart';
import '../media/sonos/speech_files.dart';
import '../media/upnp/dlna_backend.dart';
import '../storage/database.dart' show DriftDeviceStore;
import '../storage/secret_store.dart';
import 'smart_lights.dart' show JsonFileStore;

/// The channels the TV, media and device work adds, made before the device
/// service so it can route to them: the Android TV remote, Cast, DLNA,
/// ESPHome and infrared.
class TvMediaChannels {
  TvMediaChannels(SecretStore secrets, {MediaHost? mediaHost})
    : atv = AtvRemoteChannel(secrets),
      esphome = EsphomeChannel(secrets: secrets),
      mediaHost = mediaHost ?? LanMediaServer() {
    castChannel = CastChannel(cast, secrets);
    dlnaChannel = DlnaChannel(dlna, secrets);
    irChannel = IrChannel(ir);
  }

  final AtvRemoteChannel atv;
  final EsphomeChannel esphome;
  final MediaHost mediaHost;
  final cast = CastBackend();
  final dlna = DlnaBackend();
  final sonos = SonosBackend();
  final ir = IrRuntime();
  late final CastChannel castChannel;
  late final DlnaChannel dlnaChannel;
  late final IrChannel irChannel;

  Map<TransportType, DriverChannel> get channels => {
    TransportType.atvremote: atv,
    TransportType.cast: castChannel,
    TransportType.dlna: dlnaChannel,
    TransportType.esphome: esphome,
    TransportType.ir: irChannel,
  };
}

/// The commands of the TV, media and device work, and what they listen to:
/// the cross-family remote, media and casting, Sonos, Plex, WLED, ESPHome,
/// the Tuya cloud key fetch, light fades, moving scenes and music sync,
/// infrared and live mirroring.
class TvMediaRuntime {
  TvMediaRuntime._(this._core, this.channels);

  static TvMediaRuntime open(
    EngineCore core,
    TvMediaChannels channels, {
    required Directory home,
    required TvCommands tv,
    required TvPointerCommands pointer,
    required CommandHandler secretSet,
    required CommandHandler addDevice,
    required Future<Device> Function([String? id]) phone,
    required Future<ChannelReply> Function(ChannelRequest, String) act,
  }) {
    final r = TvMediaRuntime._(core, channels);
    core.atv = channels.atv;
    core.forgetters
      ..add(channels.atv.forget)
      ..add(channels.esphome.forget);
    r._remote = RemoteCommands(
      core,
      tv,
      helperText: (id, text) => pointer.typeWithHelper(id, text),
    );
    core.learnTvMac = r._remote.learnMac;
    r._subscriptions.addAll([
      channels.atv.pushes.listen((p) {
        r._remote.sawApp(p.deviceId, p.body['app']);
        core.track(core.devices.applyPush(p.deviceId, p.body).then((_) {}));
      }),
      channels.esphome.pushes.listen(
        (p) =>
            core.track(core.devices.applyPush(p.deviceId, p.body).then((_) {})),
      ),
    ]);
    final esphome = EsphomeCommands(core.devices);
    r._subscriptions.add(channels.esphome.listings.listen(esphome.saveListing));
    r._media = MediaCommands(core, [
      channels.cast,
      channels.dlna,
      channels.sonos,
      PlexBackend(),
      JellyfinBackend(),
      KodiBackend(),
    ], host: channels.mediaHost);
    final sonos = SonosCommands(
      EngineMediaThings(core),
      channels.sonos,
      host: channels.mediaHost,
      speech: platformSpeechFiles(),
    );
    channels.ir.attach(
      devices: core.devices,
      registry: core.registry,
      phone: phone,
      act: act,
    );
    final ir = IrCommands(
      channels.ir,
      devices: core.devices,
      registry: core.registry,
      allDevices: DriftDeviceStore(core.db).all,
      phone: phone,
      addDevice: addDevice,
    );
    final bus = DeviceLightBus(core.registry, core.devices);
    core.flows.lightFader = LightFader(bus).fade;
    late final LightMusicCommands music;
    final effects = r._effects = LightEffectsCommands(
      bus,
      JsonFileStore(home, 'light_effects.json'),
      emit: core.emit,
      takeFrom: (light) => music.drop(light),
    );
    music = r._music = LightMusicCommands(
      bus,
      emit: core.emit,
      takeFrom: effects.drop,
    );
    r._mirror = MirrorCommands.forEngine(core, home: home);
    r.commands = {
      ...r._remote.commands,
      ...r._media.commands,
      ...sonos.commands,
      ...PlexLinkCommands(core).commands,
      ...WledCommands(core.devices).commands,
      ...esphome.commands,
      ...TuyaCloudCommands(
        secrets: core.secrets,
        devices: DriftDeviceStore(core.db),
        registry: core.registry,
        setSecret: secretSet,
      ).commands,
      ...effects.commands,
      ...music.commands,
      ...ir.commands,
      ...r._mirror.commands,
    };
    return r;
  }

  final EngineCore _core;
  final TvMediaChannels channels;
  late final RemoteCommands _remote;
  late final MediaCommands _media;
  late final LightEffectsCommands _effects;
  late final LightMusicCommands _music;
  late final MirrorCommands _mirror;
  final _subscriptions = <StreamSubscription<Object?>>[];
  late final Map<String, CommandHandler> commands;

  /// The remote, which pairing uses to learn a TV's MAC address.
  RemoteCommands get remote => _remote;

  Future<void> close() async {
    for (final s in _subscriptions) {
      await s.cancel();
    }
    await _mirror.close();
    await _music.close();
    await _effects.close();
    await _media.close();
    await channels.atv.close();
    await channels.esphome.close();
    _core.forgetters.clear();
    _core.learnTvMac = null;
  }
}
