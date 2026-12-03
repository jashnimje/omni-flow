import 'dart:io';

import '../devices/channels.dart';
import '../transports/udp_transport.dart' show TransportTimeoutException;
import 'media_backend.dart';

/// What a media channel ([DlnaChannel], the Cast channel) does with a
/// rendered `{op, level?, value?}` command.
Future<ChannelReply> mediaChannelSend(
  MediaBackend backend,
  MediaTarget target,
  Object? rendered,
) async {
  if (rendered is! Map) {
    throw ArgumentError('a ${backend.name} command renders to {op: ...}');
  }
  final op = rendered['op'];
  try {
    switch (op) {
      case 'state':
        final np = await backend.nowPlaying(target);
        return ChannelReply(np.toJson());
      case 'play' || 'pause' || 'stop' || 'next' || 'previous' || 'toggle':
        await backend.control(target, MediaAction.parse(op)!);
      case 'volume':
        final level = _intOf(rendered['level'] ?? rendered['value']);
        if (level == null || level < 0 || level > 100) {
          throw ArgumentError('volume takes a level 0 to 100');
        }
        await backend.volume(target, level: level);
      case 'mute':
        final muted = _boolOf(rendered['value']);
        if (muted == null) throw ArgumentError('mute takes true or false');
        await backend.volume(target, muted: muted);
      default:
        throw ArgumentError(
          'op must be play, pause, toggle, stop, next, previous, volume, '
          'mute or state',
        );
    }
  } on MediaUnsupportedException catch (e) {
    throw CommandFailedException(e.message);
  } on MediaFailedException catch (e) {
    throw CommandFailedException(e.message);
  } on SocketException catch (e) {
    throw TransportTimeoutException(
      'cannot reach ${target.name} (${e.osError?.message ?? e.message})',
    );
  }
  return ChannelReply({'op': op});
}

int? _intOf(Object? v) => switch (v) {
  int i => i,
  num n => n.round(),
  String s => int.tryParse(s.trim()),
  _ => null,
};

bool? _boolOf(Object? v) => switch (v) {
  bool b => b,
  1 || '1' || 'true' || 'on' => true,
  0 || '0' || 'false' || 'off' => false,
  _ => null,
};
