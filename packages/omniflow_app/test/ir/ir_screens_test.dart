import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omniflow_app/api/ir_calls.dart';
import 'package:omniflow_app/service/ir_phone_hands.dart';
import 'package:omniflow_app/service/phone_actions.dart';
import 'package:omniflow_app/ui/ir/ir_add_page.dart';
import 'package:omniflow_app/ui/ir/ir_remote_page.dart';

import '../fake_engine.dart';
import '../screen_harness.dart';
import 'ir_fixtures.dart';

class _FakeBlaster implements IrBlaster {
  _FakeBlaster({this.has = true});

  final bool has;
  final sent = <(int, List<int>)>[];

  @override
  Future<bool> hasEmitter() async => has;

  @override
  Future<List<List<int>>> carrierFrequencies() async => [
    [30000, 60000],
  ];

  @override
  Future<Map<String, Object?>> transmit(
    int frequency,
    List<int> pattern,
  ) async {
    sent.add((frequency, pattern));
    return const {'ok': true};
  }
}

class _OtherHands implements PhoneHands {
  final ran = <String>[];

  @override
  Future<Map<String, Object?>> run(
    String action,
    Map<String, Object?> params,
  ) async {
    ran.add(action);
    return const {'ok': true};
  }

  @override
  Future<void> watch(Map<String, Object?> watch) async {}

  @override
  Future<List<Map<String, Object?>>> calendar(List<String> words) async =>
      const [];
}

Future<void> tapKey(WidgetTester tester, String key) async {
  final f = find.byKey(ValueKey(key));
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

void main() {
  group('hidden where nothing sends infrared', () {
    testWidgets('a phone with no IR blaster and no board shows no entry', (
      tester,
    ) async {
      final engine = irEngine(status: irStatus(hasEmitter: false));
      await pumpScreen(
        tester,
        engine,
        const Scaffold(body: Column(children: [IrAddEntry()])),
      );
      expect(find.byKey(const ValueKey('ir-add-hidden')), findsOneWidget);
      expect(find.byKey(const ValueKey('ir-add-entry')), findsNothing);
      expect(engine.callsOf(IrCalls.status), hasLength(1));
    });

    testWidgets('before the phone said, the entry stays hidden', (
      tester,
    ) async {
      await pumpScreen(
        tester,
        irEngine(status: irStatus(hasEmitter: null)),
        const Scaffold(body: Column(children: [IrAddEntry()])),
      );
      expect(find.byKey(const ValueKey('ir-add-entry')), findsNothing);
    });

    testWidgets('a board with an IR LED shows it on a phone without one', (
      tester,
    ) async {
      await pumpScreen(
        tester,
        irEngine(status: irStatus(hasEmitter: false, board: true)),
        const Scaffold(body: Column(children: [IrAddEntry()])),
      );
      expect(find.byKey(const ValueKey('ir-add-entry')), findsOneWidget);
    });
  });

  group('the add flow', () {
    testWidgets('tests each codeset until the TV reacts, then adds it', (
      tester,
    ) async {
      final engine = irEngine();
      await pumpScreen(tester, engine, const IrAddPage());
      await tapKey(tester, 'ir-kind-tv');
      await tapKey(tester, 'ir-add-primary-1');
      expect(engine.callsOf(IrCalls.codesets).single.$2, {'kind': 'tv'});
      expect(find.text('Hisense'), findsOneWidget);
      await tapKey(tester, 'ir-brand-Philips');
      // First codeset: send power, it did not react.
      expect(find.text('Codes 1 of 2'), findsOneWidget);
      await tapKey(tester, 'ir-send-test');
      expect(engine.callsOf(IrCalls.send).last.$2, {
        'sender': 'phone',
        'codeset': 'tv.philips',
        'key': 'power',
      });
      await tapKey(tester, 'ir-did-not-react');
      expect(find.text('Codes 2 of 2'), findsOneWidget);
      await tapKey(tester, 'ir-send-test');
      expect(engine.callsOf(IrCalls.send).last.$2['codeset'], 'tv.philips_rc5');
      await tapKey(tester, 'ir-add-primary-3');
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('ir-name')))
            .controller!
            .text,
        'Philips TV (RC5, older sets)',
      );
      await tester.enterText(find.byKey(const ValueKey('ir-name')), 'Den TV');
      await tester.enterText(find.byKey(const ValueKey('ir-room')), 'Den');
      await tapKey(tester, 'ir-add-primary-4');
      expect(engine.callsOf(IrCalls.add).single.$2, {
        'codeset': 'tv.philips_rc5',
        'sender': 'phone',
        'name': 'Den TV',
        'room': 'Den',
      });
      // The new remote's page replaces the flow.
      expect(find.byKey(const ValueKey('ir-remote-page')), findsOneWidget);
    });

    testWidgets('It reacted waits for a key to be sent', (tester) async {
      final engine = irEngine();
      await pumpScreen(tester, engine, const IrAddPage());
      await tapKey(tester, 'ir-kind-tv');
      await tapKey(tester, 'ir-add-primary-1');
      await tapKey(tester, 'ir-brand-Samsung');
      await tapKey(tester, 'ir-add-primary-3');
      expect(find.byKey(const ValueKey('ir-name')), findsNothing);
    });

    testWidgets('when no codes worked it says to learn the remote', (
      tester,
    ) async {
      final engine = irEngine();
      await pumpScreen(tester, engine, const IrAddPage());
      await tapKey(tester, 'ir-kind-tv');
      await tapKey(tester, 'ir-add-primary-1');
      await tapKey(tester, 'ir-brand-Samsung');
      await tapKey(tester, 'ir-send-test');
      await tapKey(tester, 'ir-did-not-react');
      expect(find.byKey(const ValueKey('ir-out-of-codes')), findsOneWidget);
      await tapKey(tester, 'ir-add-primary-3');
      expect(find.byKey(const ValueKey('ir-brand-Samsung')), findsOneWidget);
    });

    testWidgets('a brand with no codes says to learn it with a board', (
      tester,
    ) async {
      final engine = irEngine();
      await pumpScreen(tester, engine, const IrAddPage());
      await tapKey(tester, 'ir-kind-tv');
      await tapKey(tester, 'ir-add-primary-1');
      await tapKey(tester, 'ir-brand-Hisense');
      expect(find.byKey(const ValueKey('ir-learn-only')), findsOneWidget);
      await tapKey(tester, 'ir-add-primary-2');
      expect(find.byKey(const ValueKey('ir-send-test')), findsNothing);
    });

    testWidgets('an air conditioner is tested by turning it on', (
      tester,
    ) async {
      final engine = irEngine(status: irStatus(board: true));
      await pumpScreen(tester, engine, const IrAddPage());
      await tapKey(tester, 'ir-kind-ac');
      await tapKey(tester, 'ir-sender-den_board');
      await tapKey(tester, 'ir-add-primary-1');
      await tapKey(tester, 'ir-brand-Voltas');
      expect(find.text('Send power on'), findsOneWidget);
      await tapKey(tester, 'ir-send-test');
      expect(engine.callsOf(IrCalls.send).single.$2, {
        'sender': 'den_board',
        'codeset': 'ac.voltas',
        'key': 'power_on',
      });
    });

    testWidgets('a failed send shows why and keeps the step', (tester) async {
      final engine = irEngine();
      engine.answers[IrCalls.send] = {
        'ok': false,
        'error': {
          'type': 'unavailable',
          'message':
              'Pixel has no IR blaster. Pick an OmniFlow board with an '
              'IR LED as the sender',
        },
      };
      await pumpScreen(tester, engine, const IrAddPage());
      await tapKey(tester, 'ir-kind-tv');
      await tapKey(tester, 'ir-add-primary-1');
      await tapKey(tester, 'ir-brand-Samsung');
      await tapKey(tester, 'ir-send-test');
      expect(find.byKey(const ValueKey('ir-add-error')), findsOneWidget);
      expect(find.byKey(const ValueKey('ir-did-not-react')), findsNothing);
    });
  });

  group('the remote page', () {
    testWidgets('a TV shows its codeset keys and sends each', (tester) async {
      final engine = irEngine();
      await pumpScreen(tester, engine, const IrRemotePage(id: 'living_tv'));
      expect(find.text('Living room TV'), findsWidgets);
      for (final k in ['power', 'up', 'ok', 'mute', 'digit_0', 'digit_9']) {
        expect(find.byKey(ValueKey('ir-key-$k')), findsOneWidget, reason: k);
      }
      await tapKey(tester, 'ir-key-power');
      await tapKey(tester, 'ir-key-volume_up');
      await tapKey(tester, 'ir-key-digit_5');
      expect(
        [for (final c in engine.callsOf(IrCalls.send)) c.$2],
        [
          {'id': 'living_tv', 'key': 'power'},
          {'id': 'living_tv', 'key': 'volume_up'},
          {'id': 'living_tv', 'key': 'digit_5'},
        ],
      );
    });

    testWidgets('a sender problem shows as a banner', (tester) async {
      final engine = irEngine();
      engine.answerers['ir.remote'] = (_) =>
          tvRemote(senderProblem: 'no thing den_board');
      await pumpScreen(tester, engine, const IrRemotePage(id: 'living_tv'));
      expect(find.byKey(const ValueKey('ir-sender-problem')), findsOneWidget);
    });

    testWidgets('an AC sets temperature, mode, fan, swing and power', (
      tester,
    ) async {
      final engine = irEngine();
      await pumpScreen(tester, engine, const IrRemotePage(id: 'bedroom_ac'));
      expect(find.text('24 °C'), findsWidgets);
      // Voltas has no auto mode.
      expect(find.byKey(const ValueKey('ir-ac-mode-auto')), findsNothing);
      await tapKey(tester, 'ir-ac-warmer');
      expect(find.text('25 °C'), findsWidgets);
      await tapKey(tester, 'ir-ac-mode-heat');
      await tapKey(tester, 'ir-ac-fan-high');
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('ir-ac-swing')),
          matching: find.byType(Switch),
        ),
      );
      await tester.pumpAndSettle();
      await tapKey(tester, 'ir-ac-power');
      expect(
        [for (final c in engine.callsOf(IrCalls.ac)) c.$2],
        [
          {'id': 'bedroom_ac', 'temperature': 25},
          {'id': 'bedroom_ac', 'mode': 'heat'},
          {'id': 'bedroom_ac', 'fan': 'high'},
          {'id': 'bedroom_ac', 'swing': true},
          {'id': 'bedroom_ac', 'power': false},
        ],
      );
      expect(find.text('Off'), findsOneWidget);
    });

    testWidgets('a refused AC change goes back and says why', (tester) async {
      final engine = irEngine();
      engine.answerers.remove('ir.ac');
      engine.answers['ir.ac'] = {
        'ok': false,
        'error': {
          'type': 'timeout',
          'message': 'Pixel did not answer within 10 s',
        },
      };
      await pumpScreen(tester, engine, const IrRemotePage(id: 'bedroom_ac'));
      await tapKey(tester, 'ir-ac-warmer');
      expect(find.text('24 °C'), findsWidgets);
      expect(find.textContaining('did not answer'), findsOneWidget);
    });
  });

  group('the phone side', () {
    test('ir_transmit goes to the blaster, other actions pass on', () async {
      final blaster = _FakeBlaster();
      final other = _OtherHands();
      final hands = IrPhoneHands(other, blaster: blaster);
      expect(
        await hands.run('ir_transmit', {
          'frequency': 38000,
          'pattern': [9000, 4500, 562],
        }),
        {'ok': true},
      );
      expect(blaster.sent.single.$1, 38000);
      expect(blaster.sent.single.$2, [9000, 4500, 562]);
      await hands.run('speak', {'text': 'hi'});
      expect(other.ran, ['speak']);
      final bad = await hands.run('ir_transmit', {
        'frequency': 38000,
        'pattern': [0],
      });
      expect(bad['ok'], false);
      expect(bad['errorType'], 'invalid');
    });

    test('the phone reports its blaster once', () async {
      final engine = FakeEngine();
      await reportIrBlaster(engine, blaster: _FakeBlaster(has: false));
      expect(engine.callsOf(IrCalls.phoneIr).single.$2, {
        'hasEmitter': false,
        'frequencies': <List<int>>[],
      });
      await reportIrBlaster(engine, blaster: _FakeBlaster());
      expect(engine.callsOf(IrCalls.phoneIr).last.$2, {
        'hasEmitter': true,
        'frequencies': [
          [30000, 60000],
        ],
      });
    });

    testWidgets('with no Kotlin bridge the phone has no blaster', (
      tester,
    ) async {
      // A test has no omniflow/ir handler, as a build without the bridge.
      const blaster = AndroidIrBlaster();
      // Platform calls answer outside the test's fake clock.
      await tester.runAsync(() async {
        expect(await blaster.hasEmitter(), false);
        expect(await blaster.carrierFrequencies(), isEmpty);
        expect(
          (await blaster.transmit(38000, [560]))['errorType'],
          'unavailable',
        );
      });
    });

    testWidgets('the bridge answers are read as Kotlin gives them', (
      tester,
    ) async {
      const channel = MethodChannel(AndroidIrBlaster.channelName);
      final calls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call);
        return switch (call.method) {
          'hasIrEmitter' => true,
          'carrierFrequencies' => [
            [30000, 30000],
            [33000, 60000],
          ],
          'transmit' => throw PlatformException(
            code: 'no_emitter',
            message: 'This phone has no IR blaster',
          ),
          _ => null,
        };
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      const blaster = AndroidIrBlaster();
      final answers = await tester.runAsync(
        () async => (
          await blaster.hasEmitter(),
          await blaster.carrierFrequencies(),
          await blaster.transmit(38000, [9000, 4500]),
        ),
      );
      final (has, ranges, r) = answers!;
      expect(has, true);
      expect(ranges, [
        [30000, 30000],
        [33000, 60000],
      ]);
      expect(r, {
        'ok': false,
        'error': 'This phone has no IR blaster',
        'errorType': 'unavailable',
      });
      expect(calls.last.arguments, {
        'frequency': 38000,
        'pattern': [9000, 4500],
      });
    });
  });
}
