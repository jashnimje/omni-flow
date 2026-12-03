import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omniflow_app/ui/add/tuya_cloud_page.dart';

import '../fake_engine.dart';
import 'shots.dart';

/// The answers `tuya.cloud.*` gives for an account with a Wipro plug that
/// is a thing here, a bulb that already has its key, and a strip not added.
FakeEngine tuyaEngine({bool kept = false, bool refuse = false}) {
  final engine = FakeEngine();
  var signedIn = kept;
  engine.answerers[TuyaCloudCalls.status] = (_) => {
    'ok': true,
    'signedIn': signedIn,
    'keep': signedIn && kept,
    if (signedIn) 'region': 'in',
  };
  engine.answerers[TuyaCloudCalls.signIn] = (args) {
    if (refuse) {
      return {
        'ok': false,
        'error': {
          'type': 'invalid',
          'message':
              'The Tuya cloud refused the sign-in: the Tuya cloud said: sign '
              'invalid (code 1004). Check the Access ID, the Access Secret '
              'and the data centre of the cloud project',
        },
      };
    }
    signedIn = true;
    return {
      'ok': true,
      'signedIn': true,
      'region': args['region'],
      'keep': args['keep'],
    };
  };
  engine.answers[TuyaCloudCalls.devices] = {
    'ok': true,
    'devices': [
      {
        'id': 'bf1234567890abcdef12',
        'name': 'Hall plug',
        'product': 'Wipro Smart Plug',
        'online': true,
        'thing': {'id': 'hall_plug', 'name': 'Hall plug'},
        'hasKey': false,
      },
      {
        'id': 'bf0987654321fedcba98',
        'name': 'Bedroom bulb',
        'product': 'Wipro Smart Bulb',
        'online': false,
        'thing': {'id': 'bed_bulb', 'name': 'Bed bulb'},
        'hasKey': true,
      },
      {
        'id': 'bfaaaa0000bbbb1111cc',
        'name': 'Kitchen strip',
        'product': 'LED strip',
        'hasKey': false,
      },
    ],
  };
  engine.answerers[TuyaCloudCalls.fetch] = (args) => {
    'ok': true,
    'fetched': args['ids'],
    'failed': const [],
    'forgotten': !kept,
  };
  return engine;
}

Future<void> signIn(WidgetTester tester, {bool keep = false}) async {
  await tester.tap(find.byKey(const ValueKey('step-primary')));
  await tester.pumpAndSettle();
  await tester.enterText(
    find.byKey(const ValueKey('tuya-access-id')),
    'myaccessid123',
  );
  await tester.enterText(
    find.byKey(const ValueKey('tuya-access-secret')),
    'my-access-secret',
  );
  if (keep) await tester.tap(find.byKey(const ValueKey('tuya-keep-switch')));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadShotFonts);

  testWidgets('walks why, sign-in, devices and done', (tester) async {
    final engine = tuyaEngine();
    await pumpShotScreen(tester, engine, const TuyaCloudPage(), height: 2800);
    expect(find.byKey(const ValueKey('tuya-step-why')), findsOneWidget);
    expect(find.byKey(const ValueKey('tuya-sent')), findsOneWidget);
    await shot(tester, 'tuya-cloud-1-why');

    await signIn(tester);
    expect(find.byKey(const ValueKey('tuya-step-signin')), findsOneWidget);
    final keep = tester.widget<Switch>(
      find.byKey(const ValueKey('tuya-keep-switch')),
    );
    expect(keep.value, isFalse, reason: 'Keep is off by default');
    await tester.tap(find.byKey(const ValueKey('tuya-region-eu')));
    await tester.tap(find.byKey(const ValueKey('tuya-region-in')));
    await tester.pumpAndSettle();
    await shot(tester, 'tuya-cloud-2-signin');
    await tester.tap(find.byKey(const ValueKey('tuya-signin')));
    await tester.pumpAndSettle();
    expect(engine.callsOf(TuyaCloudCalls.signIn).single.$2, {
      'region': 'in',
      'accessId': 'myaccessid123',
      'accessSecret': 'my-access-secret',
      'keep': false,
    });

    expect(find.byKey(const ValueKey('tuya-step-devices')), findsOneWidget);
    // The thing without a key is ticked, the one with a key is not, and a
    // device not added here cannot be ticked.
    bool? ticked(String id) =>
        tester.widget<Checkbox>(find.byKey(ValueKey('tuya-pick-$id'))).value;
    expect(ticked('bf1234567890abcdef12'), isTrue);
    expect(ticked('bf0987654321fedcba98'), isFalse);
    expect(
      tester
          .widget<Checkbox>(
            find.byKey(const ValueKey('tuya-pick-bfaaaa0000bbbb1111cc')),
          )
          .onChanged,
      isNull,
    );
    expect(find.textContaining('Not added to OmniFlow yet'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('tuya-pick-bf0987654321fedcba98')),
    );
    await tester.pumpAndSettle();
    await shot(tester, 'tuya-cloud-3-devices');
    await tester.tap(find.byKey(const ValueKey('tuya-fetch')));
    await tester.pumpAndSettle();
    final ids = engine.callsOf(TuyaCloudCalls.fetch).single.$2['ids'] as List;
    expect(ids.toSet(), {'hall_plug', 'bed_bulb'});

    expect(find.byKey(const ValueKey('tuya-step-done')), findsOneWidget);
    expect(find.text('2 keys stored'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('tuya-fetched-hall_plug')),
      findsOneWidget,
    );
    expect(
      find.text('The cloud sign-in is deleted from this phone.'),
      findsOneWidget,
    );
    await shot(tester, 'tuya-cloud-4-done');
    await tester.tap(find.byKey(const ValueKey('tuya-done')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('root')), findsOneWidget);
  });

  testWidgets('sign in waits for both fields', (tester) async {
    final engine = tuyaEngine();
    await pumpShotScreen(tester, engine, const TuyaCloudPage());
    await tester.tap(find.byKey(const ValueKey('step-primary')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('tuya-access-id')),
      'myaccessid123',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tuya-signin')));
    await tester.pumpAndSettle();
    expect(engine.callsOf(TuyaCloudCalls.signIn), isEmpty);
  });

  testWidgets('a refused sign-in stays on the step and says why', (
    tester,
  ) async {
    final engine = tuyaEngine(refuse: true);
    await pumpShotScreen(tester, engine, const TuyaCloudPage());
    await signIn(tester);
    await tester.tap(find.byKey(const ValueKey('tuya-signin')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('tuya-step-signin')), findsOneWidget);
    expect(find.byKey(const ValueKey('tuya-error')), findsOneWidget);
    expect(engine.callsOf(TuyaCloudCalls.devices), isEmpty);
  });

  testWidgets('a kept sign-in goes straight to the devices and can be '
      'forgotten', (tester) async {
    final engine = tuyaEngine(kept: true);
    await pumpShotScreen(tester, engine, const TuyaCloudPage());
    expect(find.text('Pick devices'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('step-primary')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('tuya-step-devices')), findsOneWidget);
    expect(engine.callsOf(TuyaCloudCalls.signIn), isEmpty);
    await tester.tap(find.byKey(const ValueKey('tuya-forget')));
    await tester.pumpAndSettle();
    expect(engine.callsOf(TuyaCloudCalls.forget), hasLength(1));
    expect(find.byKey(const ValueKey('tuya-step-signin')), findsOneWidget);
  });
}
