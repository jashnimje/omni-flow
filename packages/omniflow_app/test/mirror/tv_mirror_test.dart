import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omniflow_app/ui/tv/tv_controller.dart';
import 'package:omniflow_app/ui/tv/tv_mirror.dart';

import '../fake_engine.dart';
import '../screen_harness.dart';

/// Stands in for MediaCodec and the Flutter texture: records what the page
/// asks for and hands out texture ids.
class FakeDecoder implements MirrorDecoder {
  FakeDecoder({this.available = true});

  @override
  final bool available;
  final opened = <Map<String, Object?>>[];
  final closed = <int>[];
  final eventsOut = StreamController<MirrorDecoderEvent>.broadcast();
  var fail = false;
  var _next = 7;

  @override
  Future<int> open({
    required String socket,
    required String token,
    required int width,
    required int height,
  }) async {
    if (fail) throw StateError('no decoder');
    opened.add({
      'socket': socket,
      'token': token,
      'width': width,
      'height': height,
    });
    return _next++;
  }

  @override
  Future<void> close(int texture) async => closed.add(texture);

  @override
  Stream<MirrorDecoderEvent> get events => eventsOut.stream;
}

const _socket = '/data/user/0/app/files/omniflow/mirror/0123456789abcdef.sock';
final _token = 'ab' * 32;

void main() {
  late FakeEngine engine;
  late FakeDecoder decoder;
  late TvController tv;
  var frames = 0;
  var sessions = 0;

  setUp(() {
    frames = 0;
    sessions = 0;
    engine = FakeEngine();
    engine.answerers['tv.mirror.start'] = (args) => {
      'ok': true,
      'session': 'mirror-${++sessions}',
      'id': args['id'],
      'codec': 'h264',
      'width': 1280,
      'height': 720,
      'socket': _socket,
      'token': _token,
    };
    engine.answerers['tv.mirror.status'] = (args) => {
      'ok': true,
      'session': args['session'],
      'frames': frames += 30,
      'seconds': frames / 30,
    };
    decoder = FakeDecoder();
    tv = TvController(
      client: engine,
      id: 'lounge_tv',
      poll: const Duration(hours: 1),
    );
  });

  tearDown(() => tv.dispose());

  Widget page() => TvMirrorPage(
    tv: tv,
    decoder: decoder,
    serverFile: () async => '/tmp/scrcpy-server-v5.0.1',
  );

  testWidgets('starts the mirror, draws it on the texture and sends a tap '
      'where it lands', (tester) async {
    await pumpScreen(tester, engine, page());
    final start = engine.callsOf('tv.mirror.start').single.$2;
    expect(start, {
      'id': 'lounge_tv',
      'server': '/tmp/scrcpy-server-v5.0.1',
      'maxSize': 1280,
    });
    expect(decoder.opened.single, {
      'socket': _socket,
      'token': _token,
      'width': 1280,
      'height': 720,
    });
    final texture = tester.widget<Texture>(
      find.byKey(const ValueKey('tv-mirror-texture')),
    );
    expect(texture.textureId, 7);
    expect(find.textContaining('1280 x 720'), findsOneWidget);

    final box = tester.getRect(find.byKey(const ValueKey('tv-mirror-touch')));
    await tester.tapAt(box.topLeft + Offset(box.width * 0.25, box.height / 2));
    await tester.pumpAndSettle();
    final tap = engine.callsOf('tv.input.tap').single.$2;
    expect(tap['x'] as double, closeTo(0.25, 0.02));
    expect(tap['y'] as double, closeTo(0.5, 0.02));

    await tester.drag(
      find.byKey(const ValueKey('tv-mirror-touch')),
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    expect(engine.callsOf('tv.input.swipe'), hasLength(1));

    // Two status reads a second apart give the frame rate.
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.textContaining('30 pictures a second'), findsOneWidget);
  });

  testWidgets('a decoder size event reshapes the picture', (tester) async {
    await pumpScreen(tester, engine, page());
    decoder.eventsOut.add((
      texture: 7,
      event: 'size',
      width: 720,
      height: 1280,
      reason: null,
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('720 x 1280'), findsOneWidget);
    expect(find.byKey(const ValueKey('tv-screen-portrait')), findsOneWidget);
  });

  testWidgets('picking another quality starts a new session at that size', (
    tester,
  ) async {
    await pumpScreen(tester, engine, page());
    await tester.tap(find.byKey(const ValueKey('tv-mirror-quality-1920')));
    await tester.pumpAndSettle();
    expect(engine.callsOf('tv.mirror.stop').single.$2, {'session': 'mirror-1'});
    expect(decoder.closed, [7]);
    expect(
      [for (final c in engine.callsOf('tv.mirror.start')) c.$2['maxSize']],
      [1280, 1920],
    );
    expect(
      tester
          .widget<Texture>(find.byKey(const ValueKey('tv-mirror-texture')))
          .textureId,
      8,
    );
  });

  testWidgets('a session that ends by itself says why and starts again', (
    tester,
  ) async {
    await pumpScreen(tester, engine, page());
    engine.eventsOut.add({
      'event': 'tv.mirror.ended',
      'session': 'mirror-1',
      'reason': 'connection_lost',
    });
    await tester.pumpAndSettle();
    expect(find.text('The connection to the TV dropped.'), findsOneWidget);
    expect(decoder.closed, [7]);
    expect(find.byKey(const ValueKey('tv-mirror-texture')), findsNothing);
    await tester.tap(find.text('Start again'));
    await tester.pumpAndSettle();
    expect(engine.callsOf('tv.mirror.start'), hasLength(2));
    expect(find.byKey(const ValueKey('tv-mirror-texture')), findsOneWidget);
  });

  testWidgets('an event for another session changes nothing', (tester) async {
    await pumpScreen(tester, engine, page());
    engine.eventsOut.add({
      'event': 'tv.mirror.ended',
      'session': 'mirror-99',
      'reason': 'tv_closed',
    });
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('tv-mirror-texture')), findsOneWidget);
    expect(decoder.closed, isEmpty);
  });

  testWidgets('a start the engine refuses shows its message', (tester) async {
    engine.answerers.remove('tv.mirror.start');
    engine.answers['tv.mirror.start'] = {
      'ok': false,
      'error': {
        'type': 'needs_user',
        'message': 'Lounge TV is not paired with OmniFlow yet.',
      },
    };
    await pumpScreen(tester, engine, page());
    expect(find.byKey(const ValueKey('tv-mirror-stopped')), findsOneWidget);
    expect(find.textContaining('not paired'), findsOneWidget);
    expect(decoder.opened, isEmpty);
  });

  testWidgets('a decoder that cannot start stops the session on the TV', (
    tester,
  ) async {
    decoder.fail = true;
    await pumpScreen(tester, engine, page());
    expect(engine.callsOf('tv.mirror.stop').single.$2, {'session': 'mirror-1'});
    expect(
      find.text('This phone could not start a video decoder.'),
      findsOneWidget,
    );
  });

  testWidgets('without a decoder the page points at the Screen tab and the '
      'CLI', (tester) async {
    decoder = FakeDecoder(available: false);
    await pumpScreen(tester, engine, page());
    expect(find.byKey(const ValueKey('tv-mirror-unsupported')), findsOneWidget);
    expect(find.textContaining('omni mirror lounge_tv'), findsOneWidget);
    expect(engine.callsOf('tv.mirror.start'), isEmpty);
  });

  testWidgets('leaving the page stops the mirror and frees the texture', (
    tester,
  ) async {
    await pumpScreen(tester, engine, page());
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(engine.callsOf('tv.mirror.stop').single.$2, {'session': 'mirror-1'});
    expect(decoder.closed, [7]);
  });

  testWidgets('the app going to the background stops it, and coming back '
      'starts it again', (tester) async {
    await pumpScreen(tester, engine, page());
    final binding = tester.binding;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pumpAndSettle();
    expect(engine.callsOf('tv.mirror.stop'), hasLength(1));
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(engine.callsOf('tv.mirror.start'), hasLength(2));
    expect(find.byKey(const ValueKey('tv-mirror-texture')), findsOneWidget);
  });

  test('every end reason has its own words', () {
    expect(endedWords('tv_closed', 'TV'), 'The TV stopped sending its screen.');
    expect(endedWords('no_decoder', 'phone'), contains('did not start'));
    expect(endedWords('stopped', 'TV'), 'The mirror stopped.');
  });
}
