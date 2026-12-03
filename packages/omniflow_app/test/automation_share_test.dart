import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:omniflow_app/api/engine_calls.dart';
import 'package:omniflow_app/state/providers.dart';
import 'package:omniflow_app/ui/automations/automations.dart';
import 'package:omniflow_app/ui/automations/new_automation.dart'
    show TemplateGallery;
import 'package:omniflow_app/ui/automations/share_automation.dart';
import 'package:omniflow_app/ui/theme.dart';

import 'automations_fixtures.dart';
import 'fake_engine.dart';

const _spec = <String, Object?>{
  'name': 'Hall at night',
  'when': [
    {'time': '22:00'},
  ],
  'then': [
    {
      'do': 'desk_lamp.power',
      'params': {'value': true},
    },
  ],
};

final _automationFile = jsonEncode({
  'kind': 'omniflow.automation',
  'version': 1,
  'form': 'rule',
  'name': 'Hall at night',
  'spec': _spec,
});

final _templateFile = jsonEncode({
  'kind': 'omniflow.template',
  'version': 1,
  'template': {'name': 'Night light', 'placeholders': [], 'spec': _spec},
});

/// Pumps a page that pushes [page], with [overrides] on top of the engine.
Future<void> _pump(
  WidgetTester tester,
  FakeEngine engine,
  Widget page, {
  List<Override> overrides = const [],
}) async {
  tester.view.physicalSize = const Size(1236, 5400);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        engineConnectionProvider.overrideWithValue(engine),
        ...overrides,
      ],
      child: MaterialApp(
        theme: omniTheme(),
        scaffoldMessengerKey: messengerKey,
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                key: const ValueKey('open-page'),
                onPressed: () =>
                    Navigator.of(context)
                        .push(MaterialPageRoute<void>(builder: (_) => page)),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('open-page')));
  await tester.pumpAndSettle();
}

typedef _Shared = ({String fileName, String text, bool asFile, String subject});

Override _shareInto(List<_Shared> out) => shareOutProvider.overrideWithValue(
  ({
    required fileName,
    required text,
    required asFile,
    required subject,
  }) async => out.add((
    fileName: fileName,
    text: text,
    asFile: asFile,
    subject: subject,
  )),
);

void main() {
  late FakeEngine engine;

  setUp(() {
    engine = automationsEngine()
      ..answers['automation.get'] = {
        'ok': true,
        'id': 'hall',
        'name': 'Hall at night',
        'source': 'rule',
        'spec': _spec,
        'approved': true,
        'revision': 'r1',
        'flow': {'nodes': []},
      }
      ..answers['automation.export'] = {
        'ok': true,
        'fileName': 'hall.omniflow.json',
        'text': _automationFile,
      };
  });

  group('share', () {
    testWidgets('an automation goes out as a file or as text', (tester) async {
      final shared = <_Shared>[];
      await _pump(
        tester,
        engine,
        const RuleEditorPage(id: 'hall'),
        overrides: [_shareInto(shared)],
      );
      await tapKey(tester, 'rule-menu');
      await tapKey(tester, 'rule-share');
      expect(find.text('Share Hall at night'), findsOneWidget);
      await tapKey(tester, 'share-as-file');
      expect(engine.callsOf('automation.export').single.$2, {'id': 'hall'});
      expect(shared.single.asFile, isTrue);
      expect(shared.single.fileName, 'hall.omniflow.json');
      expect(shared.single.text, _automationFile);

      await tapKey(tester, 'rule-menu');
      await tapKey(tester, 'rule-share');
      await tapKey(tester, 'share-as-text');
      expect(shared.last.asFile, isFalse);
      expect(shared.last.text, _automationFile);
    });

    testWidgets('a saved rule becomes a template under the name given', (
      tester,
    ) async {
      engine.answers['automation.template.save'] = {
        'ok': true,
        'template': {'id': 'my_nights', 'name': 'Nights'},
      };
      await _pump(tester, engine, const RuleEditorPage(id: 'hall'));
      await tapKey(tester, 'rule-menu');
      await tapKey(tester, 'rule-save-template');
      await tester.enterText(
        find.byKey(const ValueKey('prompt-field')),
        'Nights',
      );
      await tester.pump();
      await tapKey(tester, 'prompt-save');
      expect(engine.callsOf('automation.template.save').single.$2, {
        'id': 'hall',
        'name': 'Nights',
      });
      expect(find.textContaining('under Your templates'), findsOneWidget);
    });
  });

  group('import', () {
    testWidgets('a file is checked, each missing thing pointed at one of '
        'yours, and a risky import goes to approval', (tester) async {
      engine.answerers['automation.import'] = (args) => args['check'] == true
          ? {
              'ok': true,
              'form': 'rule',
              'name': 'Hall at night',
              'missing': [
                {'id': 'hall_light', 'name': 'Hall light'},
              ],
            }
          : {
              'ok': true,
              'id': 'hall_at_night',
              'name': 'Hall at night',
              'approved': false,
              'highRisk': true,
              'waitsForApproval': true,
            };
      await _pump(
        tester,
        engine,
        const ImportPage(),
        overrides: [
          pickSharedFileProvider.overrideWithValue(() async => _automationFile),
        ],
      );
      expect(buttonEnabled(tester, 'import-commit'), isFalse);
      await tapKey(tester, 'import-pick');
      expect(find.text('Check it'), findsOneWidget);
      await tapKey(tester, 'import-commit');
      expect(engine.callsOf('automation.import').single.$2, {
        'text': _automationFile,
        'check': true,
      });
      expect(find.text('Hall at night'), findsWidgets);
      expect(find.text('Instead of Hall light'), findsOneWidget);
      expect(
        buttonEnabled(tester, 'import-commit'),
        isFalse,
        reason: 'each missing thing needs one of yours first',
      );
      await tapKey(tester, 'import-use-hall_light-desk_lamp');
      await tapKey(tester, 'import-commit');
      expect(engine.callsOf('automation.import').last.$2, {
        'text': _automationFile,
        'things': {'hall_light': 'desk_lamp'},
      });
      expect(find.byType(ReviewPage), findsOneWidget);
      expect(
        find.text('Added Hall at night. It runs once you approve it'),
        findsOneWidget,
      );
    });

    testWidgets('a refused file shows why, and pasted text that is not ours '
        'says so', (tester) async {
      engine.answers['automation.import'] = {
        'ok': false,
        'error': {
          'type': 'invalid',
          'message': 'This file was made by a newer OmniFlow',
          'issues': [
            {'path': 'version', 'message': 'must be at most 1'},
          ],
        },
      };
      await _pump(tester, engine, const ImportPage());
      await tester.enterText(
        find.byKey(const ValueKey('import-text')),
        'hello',
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('import-not-ours')), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('import-text')),
        _automationFile,
      );
      await tester.pump();
      await tapKey(tester, 'import-commit');
      expect(find.byKey(const ValueKey('import-error')), findsOneWidget);
      expect(find.textContaining('must be at most 1'), findsOneWidget);
    });

    testWidgets('a template file adds a template', (tester) async {
      engine.answers['automation.template.import'] = {
        'ok': true,
        'template': {'id': 'my_night_light', 'name': 'Night light'},
      };
      await _pump(tester, engine, const ImportPage());
      await tester.enterText(
        find.byKey(const ValueKey('import-text')),
        _templateFile,
      );
      await tester.pump();
      expect(find.text('Add the template'), findsOneWidget);
      await tapKey(tester, 'import-commit');
      expect(engine.callsOf('automation.template.import').single.$2, {
        'text': _templateFile,
      });
      expect(engine.callsOf('automation.import'), isEmpty);
      expect(find.byType(ImportPage), findsNothing);
    });
  });

  group('saved templates', () {
    const mine = AutomationTemplate(
      id: 'my_night_light',
      name: 'Night light',
      description: 'Saved from Hall at night',
      category: 'Your templates',
      user: true,
      imported: true,
      spec: _spec,
    );

    testWidgets('show under Your templates in the gallery', (tester) async {
      await pumpPage(
        tester,
        engine,
        Scaffold(
          body: SingleChildScrollView(
            child: TemplateGallery(templates: const [mine], onPick: (_) {}),
          ),
        ),
      );
      expect(find.text('Your templates'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('template-my_night_light')),
        findsOneWidget,
      );
    });

    testWidgets('an imported one saves its rule as someone else\'s, and can '
        'be shared or removed', (tester) async {
      final shared = <_Shared>[];
      engine.answers['automation.templates'] = {
        'ok': true,
        'templates': [
          {...mine.toJsonForTest(), 'spec': _spec, 'filled': true},
        ],
      };
      engine.answers['automation.template.export'] = {
        'ok': true,
        'fileName': 'my_night_light.omniflow-template.json',
        'text': _templateFile,
      };
      await _pump(
        tester,
        engine,
        const TemplatePage(template: mine),
        overrides: [_shareInto(shared)],
      );
      expect(find.byKey(const ValueKey('template-shared')), findsOneWidget);
      await tapKey(tester, 'template-share');
      await tapKey(tester, 'share-as-file');
      expect(shared.single.fileName, 'my_night_light.omniflow-template.json');

      await tapKey(tester, 'template-continue');
      expect(find.byKey(const ValueKey('rule-from-shared')), findsOneWidget);
      await tapKey(tester, 'rule-save');
      expect(engine.callsOf('automation.save').last.$2['trusted'], isFalse);
    });

    testWidgets('removing one asks first', (tester) async {
      await _pump(tester, engine, const TemplatePage(template: mine));
      await tapKey(tester, 'template-remove');
      await tapKey(tester, 'confirm');
      expect(engine.callsOf('automation.template.remove').single.$2, {
        'id': 'my_night_light',
      });
      expect(find.byType(TemplatePage), findsNothing);
    });
  });
}

extension on AutomationTemplate {
  Map<String, Object?> toJsonForTest() => {
    'id': id,
    'name': name,
    'description': description,
    'category': category,
    'user': user,
    'imported': imported,
    'placeholders': const [],
  };
}
