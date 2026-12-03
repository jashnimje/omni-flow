import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../../api/engine_calls.dart' show Json;
import '../../api/tv_calls.dart';
import '../../state/providers.dart' show errorMessage;
import '../design/design.dart';
import 'tv_controller.dart';
import 'tv_screen.dart' show ScreenFit;

/// The live mirror's commands and their argument shapes.
abstract final class MirrorCalls {
  static const start = 'tv.mirror.start';
  static const stop = 'tv.mirror.stop';
  static const status = 'tv.mirror.status';
  static const ended = 'tv.mirror.ended';

  /// The scrcpy server the app carries, which the engine checks by hash.
  static const serverAsset = 'assets/mirror/scrcpy-server-v5.0.1';

  static Json startArgs(String id, {required String server, int? maxSize}) => {
    'id': id,
    'server': server,
    'maxSize': ?maxSize,
  };

  static Json sessionArgs(String session) => {'session': session};
}

/// What the scrcpy licence page entry says, added once at start up.
void registerMirrorLicence() {
  LicenseRegistry.addLicense(() async* {
    final notice = await rootBundle.loadString(
      'assets/third_party/scrcpy/NOTICE',
    );
    final licence = await rootBundle.loadString(
      'assets/third_party/scrcpy/LICENSE',
    );
    yield LicenseEntryWithLineBreaks(['scrcpy'], '$notice\n\n$licence');
  });
}

/// Something the decoder reports about one texture.
typedef MirrorDecoderEvent = ({
  int texture,
  String event,
  int? width,
  int? height,
  String? reason,
});

/// The native video decoder that draws a mirror session on a texture.
abstract interface class MirrorDecoder {
  /// Whether this platform has one.
  bool get available;

  /// Connects to [socket], sends [token] and starts drawing. The texture id.
  Future<int> open({
    required String socket,
    required String token,
    required int width,
    required int height,
  });

  Future<void> close(int texture);

  Stream<MirrorDecoderEvent> get events;
}

/// [MirrorDecoder] on Android: MirrorDecoderBridge, MediaCodec onto a
/// Flutter texture, on omniflow/mirror.
class PlatformMirrorDecoder implements MirrorDecoder {
  PlatformMirrorDecoder._() {
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'event' || call.arguments is! Map) return;
      final a = call.arguments as Map;
      final texture = (a['texture'] as num?)?.toInt();
      if (texture == null) return;
      _events.add((
        texture: texture,
        event: '${a['event']}',
        width: (a['width'] as num?)?.toInt(),
        height: (a['height'] as num?)?.toInt(),
        reason: a['reason'] as String?,
      ));
    });
  }

  static final instance = PlatformMirrorDecoder._();

  static const _channel = MethodChannel('omniflow/mirror');
  final _events = StreamController<MirrorDecoderEvent>.broadcast();

  @override
  bool get available => !kIsWeb && Platform.isAndroid;

  @override
  Future<int> open({
    required String socket,
    required String token,
    required int width,
    required int height,
  }) async {
    final id = await _channel.invokeMethod<int>('open', {
      'socket': socket,
      'token': token,
      'width': width,
      'height': height,
    });
    if (id == null) throw StateError('the decoder did not start');
    return id;
  }

  @override
  Future<void> close(int texture) =>
      _channel.invokeMethod<void>('close', {'texture': texture});

  @override
  Stream<MirrorDecoderEvent> get events => _events.stream;
}

/// The bundled server as a file the engine can read and check.
Future<String> bundledMirrorServer() async {
  final data = await rootBundle.load(MirrorCalls.serverAsset);
  final dir = await getTemporaryDirectory();
  final file = File('${dir.path}/${MirrorCalls.serverAsset.split('/').last}');
  await file.writeAsBytes(data.buffer.asUint8List(), flush: true);
  return file.path;
}

/// The picture sizes the page offers, as the longer side in pixels.
const mirrorQualities = <(String, int)>[
  ('Light', 960),
  ('Clear', 1280),
  ('Sharp', 1920),
];

enum _Phase { starting, live, ended, failed, unsupported }

/// The TV's screen at video frame rates. The TV runs the scrcpy server, the
/// engine reads its video over ADB and hands it to the phone's decoder on a
/// private socket, and the picture draws on a texture. A tap or swipe on it
/// goes to the TV. The mirror stops when the page closes or the app goes to
/// the background, and starts again when it comes back.
class TvMirrorPage extends StatefulWidget {
  const TvMirrorPage({
    super.key,
    required this.tv,
    this.decoder,
    this.serverFile = bundledMirrorServer,
  });

  final TvController tv;

  /// The decoder; [PlatformMirrorDecoder] when null.
  final MirrorDecoder? decoder;

  /// Where the server file the engine pushes is.
  final Future<String> Function() serverFile;

  @override
  State<TvMirrorPage> createState() => _TvMirrorPageState();
}

class _TvMirrorPageState extends State<TvMirrorPage> {
  late final MirrorDecoder _decoder =
      widget.decoder ?? PlatformMirrorDecoder.instance;
  late final AppLifecycleListener _lifecycle;
  StreamSubscription<Json>? _engineEvents;
  StreamSubscription<MirrorDecoderEvent>? _decoderEvents;
  Timer? _poll;

  var _phase = _Phase.starting;
  String? _message;
  String? _session;
  int? _texture;
  Size _size = const Size(1920, 1080);
  var _maxSize = 1280;
  double? _fps;
  int? _lastFrames;
  double? _lastSeconds;
  var _resume = false;

  Offset? _dragFrom;
  Offset? _dragTo;
  DateTime? _dragAt;

  TvController get tv => widget.tv;

  @override
  void initState() {
    super.initState();
    _engineEvents = tv.client.events.listen(_onEngineEvent);
    _decoderEvents = _decoder.events.listen(_onDecoderEvent);
    _lifecycle = AppLifecycleListener(
      // The decoder's surface goes in the background, and the TV keeps
      // encoding for nobody, so the session ends and starts again.
      onHide: () {
        _resume = _phase == _Phase.live || _phase == _Phase.starting;
        unawaited(_end());
      },
      onShow: () {
        if (_resume) unawaited(_start());
        _resume = false;
      },
    );
    unawaited(_start());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _engineEvents?.cancel();
    _decoderEvents?.cancel();
    unawaited(_end());
    super.dispose();
  }

  Future<void> _start() async {
    if (!_decoder.available) {
      setState(() => _phase = _Phase.unsupported);
      return;
    }
    setState(() {
      _phase = _Phase.starting;
      _message = null;
      _fps = null;
    });
    final String server;
    try {
      server = await widget.serverFile();
    } on Object {
      _fail('This build of OmniFlow does not carry the mirror server.');
      return;
    }
    final r = await tv.client.call(
      MirrorCalls.start,
      MirrorCalls.startArgs(tv.id, server: server, maxSize: _maxSize),
    );
    if (!mounted) {
      if (r['ok'] == true) await _stopSession('${r['session']}');
      return;
    }
    if (r['ok'] != true) {
      _fail(errorMessage(r));
      return;
    }
    final session = '${r['session']}';
    final width = (r['width'] as num?)?.toInt() ?? 0;
    final height = (r['height'] as num?)?.toInt() ?? 0;
    final int texture;
    try {
      texture = await _decoder.open(
        socket: '${r['socket']}',
        token: '${r['token']}',
        width: width,
        height: height,
      );
    } on Object {
      await _stopSession(session);
      _fail('This phone could not start a video decoder.');
      return;
    }
    if (!mounted) {
      await _decoder.close(texture);
      await _stopSession(session);
      return;
    }
    setState(() {
      _session = session;
      _texture = texture;
      if (width > 0 && height > 0) {
        _size = Size(width.toDouble(), height.toDouble());
      }
      _phase = _Phase.live;
      _lastFrames = null;
    });
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(seconds: 1), (_) => _readStatus());
  }

  void _fail(String message) {
    if (!mounted) return;
    setState(() {
      _phase = _Phase.failed;
      _message = message;
    });
  }

  Future<void> _readStatus() async {
    final session = _session;
    if (session == null) return;
    final r = await tv.client.call(
      MirrorCalls.status,
      MirrorCalls.sessionArgs(session),
    );
    if (!mounted || r['ok'] != true || session != _session) return;
    final frames = (r['frames'] as num?)?.toInt() ?? 0;
    // The session's own clock, so the rate is pictures over the time the
    // engine counted them in.
    final seconds = (r['seconds'] as num?)?.toDouble() ?? 0;
    final last = _lastFrames;
    final at = _lastSeconds;
    setState(() {
      if (last != null && at != null && seconds > at) {
        _fps = (frames - last) / (seconds - at);
      }
      _lastFrames = frames;
      _lastSeconds = seconds;
    });
  }

  void _onEngineEvent(Json e) {
    if (e['event'] != MirrorCalls.ended || e['session'] != _session) return;
    unawaited(_closeTexture());
    if (!mounted) return;
    setState(() {
      _session = null;
      _phase = _Phase.ended;
      _message = endedWords('${e['reason']}', tv.noun);
    });
  }

  void _onDecoderEvent(MirrorDecoderEvent e) {
    if (e.texture != _texture || !mounted) return;
    if (e.event == 'size' && e.width != null && e.height != null) {
      setState(() => _size = Size(e.width!.toDouble(), e.height!.toDouble()));
    } else if (e.event == 'ended' && _phase == _Phase.live) {
      unawaited(_end(phase: _Phase.ended));
      setState(
        () => _message =
            'This phone stopped showing the picture. Start it '
            'again to go on.',
      );
    }
  }

  Future<void> _closeTexture() async {
    final texture = _texture;
    _texture = null;
    if (texture != null) await _decoder.close(texture);
  }

  Future<void> _stopSession(String session) =>
      tv.client.call(MirrorCalls.stop, MirrorCalls.sessionArgs(session));

  /// Ends the session and the decoder, and shows [phase] when given.
  Future<void> _end({_Phase? phase}) async {
    _poll?.cancel();
    _poll = null;
    final session = _session;
    _session = null;
    await _closeTexture();
    if (session != null) await _stopSession(session);
    if (phase != null && mounted) setState(() => _phase = phase);
  }

  Future<void> _quality(int maxSize) async {
    if (maxSize == _maxSize) return;
    setState(() => _maxSize = maxSize);
    await _end();
    await _start();
  }

  Offset? _fraction(Offset local, Size box) =>
      box.isEmpty ? null : Offset(local.dx / box.width, local.dy / box.height);

  Future<void> _tap(Offset local, Size box) async {
    final f = _fraction(local, box);
    if (f == null) return;
    await tv.call(TvCalls.tap, TvCalls.tapArgs(tv.id, f.dx, f.dy));
  }

  Future<void> _swipe(Offset from, Offset to, Size box, Duration took) async {
    final a = _fraction(from, box);
    final b = _fraction(to, box);
    if (a == null || b == null) return;
    await tv.call(
      TvCalls.swipe,
      TvCalls.swipeArgs(tv.id, a, b, ms: took.inMilliseconds.clamp(50, 2000)),
    );
  }

  @override
  Widget build(BuildContext context) => DetailPage(
    title: 'Live mirror',
    children: (context) => [
      if (_phase == _Phase.unsupported)
        OmniEmptyState(
          key: const ValueKey('tv-mirror-unsupported'),
          icon: OmniIcons.computer,
          title: 'Live mirror runs in the Android app',
          message:
              'Here the Screen tab shows a fresh picture as fast as the '
              '${tv.noun} makes them. To save the live video, run omni mirror '
              '${tv.id} --out FILE.h264.',
        )
      else ...[
        ScreenFit(
          portrait: _size.height > _size.width,
          child: AspectRatio(
            aspectRatio: _size.width / _size.height,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(OmniShape.md),
              child: ColoredBox(color: Colors.black, child: _picture()),
            ),
          ),
        ),
        const SizedBox(height: OmniSpace.sm),
        if (_phase == _Phase.live)
          Text(
            'Tap or swipe on the picture to touch the ${tv.noun}.',
            key: const ValueKey('tv-mirror-hint'),
            style: OmniText.captionOf(context),
          ),
        if (_phase == _Phase.failed || _phase == _Phase.ended)
          OmniBanner.warning(
            _message ?? 'The mirror stopped.',
            key: const ValueKey('tv-mirror-stopped'),
            actionLabel: 'Start again',
            onAction: _start,
          ),
        OmniListRow(
          key: const ValueKey('tv-mirror-status'),
          icon: OmniIcons.screen,
          title: switch (_phase) {
            _Phase.live => 'Live',
            _Phase.starting => 'Starting the mirror',
            _ => 'Stopped',
          },
          subtitle: _phase == _Phase.live
              ? [
                  if (_fps != null) '${_fps!.round()} pictures a second',
                  '${_size.width.round()} x ${_size.height.round()}',
                ].join(' · ')
              : _phase == _Phase.starting
              ? 'Asking the ${tv.noun} for its screen'
              : 'Not showing the screen',
        ),
        const OmniSectionHeader('Picture'),
        Wrap(
          spacing: 6,
          children: [
            for (final (label, size) in mirrorQualities)
              OmniFilterChip(
                key: ValueKey('tv-mirror-quality-$size'),
                label: label,
                selected: _maxSize == size,
                onTap: _phase == _Phase.starting ? null : () => _quality(size),
              ),
          ],
        ),
      ],
    ],
  );

  Widget _picture() {
    final texture = _texture;
    if (_phase == _Phase.starting || texture == null) {
      return Center(
        child: _phase == _Phase.starting
            ? const CircularProgressIndicator()
            : Icon(OmniIcons.screen, color: Colors.white54, size: 48),
      );
    }
    return LayoutBuilder(
      builder: (context, box) => Semantics(
        label: "The ${tv.noun}'s screen, live",
        image: true,
        child: RawGestureDetector(
          key: const ValueKey('tv-mirror-touch'),
          gestures: {
            _TouchRecognizer:
                GestureRecognizerFactoryWithHandlers<_TouchRecognizer>(
                  _TouchRecognizer.new,
                  (r) {
                    r
                      ..dragStartBehavior = DragStartBehavior.down
                      ..onStart = (d) {
                        _dragFrom = _dragTo = d.localPosition;
                        _dragAt = DateTime.now();
                      }
                      ..onUpdate = (d) {
                        _dragTo = d.localPosition;
                      }
                      ..onEnd = (_) => _touched(box.biggest);
                  },
                ),
          },
          child: Texture(
            key: const ValueKey('tv-mirror-texture'),
            textureId: texture,
          ),
        ),
      ),
    );
  }

  /// A touch that barely moved is a tap where it started; one that moved is
  /// a swipe from there to where it ended, as long as it took.
  void _touched(Size box) {
    final from = _dragFrom;
    final to = _dragTo;
    final at = _dragAt;
    if (from == null || to == null || at == null) return;
    if ((to - from).distance < kTouchSlop) {
      unawaited(_tap(from, box));
    } else {
      unawaited(_swipe(from, to, box, DateTime.now().difference(at)));
    }
  }
}

/// Takes every touch on the picture at once, so a swipe on it goes to the
/// TV instead of scrolling the page.
class _TouchRecognizer extends PanGestureRecognizer {
  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }
}

/// What the page says when a session ended by itself.
String endedWords(String reason, String noun) => switch (reason) {
  'tv_closed' => 'The $noun stopped sending its screen.',
  'connection_lost' => 'The connection to the $noun dropped.',
  'no_decoder' => 'This phone did not start showing the picture in time.',
  'bad_stream' => 'The $noun sent a picture this phone could not read.',
  'shutdown' => 'OmniFlow stopped the mirror.',
  _ => 'The mirror stopped.',
};
