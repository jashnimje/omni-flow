import 'package:flutter/material.dart';

import '../../rules/rule_spec.dart';
import '../design/design.dart';
import 'form_parts.dart';

/// What a run mode does when the automation starts again while it is
/// still running, in plain words.
String runModeWords(String mode) => switch (mode) {
  RunModes.restart => 'Start over',
  RunModes.queued => 'Run one after another',
  RunModes.parallel => 'Run side by side',
  _ => 'Ignore new starts while running',
};

String _runModeDetail(String mode) => switch (mode) {
  RunModes.restart => 'Stops the run going now and starts again',
  RunModes.queued => 'Each new start waits for the one before',
  RunModes.parallel => 'Each start runs at once, beside the others',
  _ => 'A start while it runs is dropped',
};

/// Picks how the automation handles a start while it runs. A rule with a
/// keep step takes only the two that answer every change.
Future<String?> pickRunMode(
  BuildContext context,
  String current, {
  bool keeps = false,
}) => showPickerSheet<String>(
  context,
  title: 'If it starts again while running',
  subtitle: keeps ? 'With a keep step, every change must be answered.' : null,
  selected: current,
  sections: [
    PickerSection([
      for (final mode in keeps ? RunModes.forKeeps : RunModes.all)
        PickerItem(
          key: ValueKey('run-mode-$mode'),
          value: mode,
          title: runModeWords(mode),
          subtitle: _runModeDetail(mode),
          icon: OmniIcons.repeat,
        ),
    ]),
  ],
);

/// Picks the least time between two runs, in seconds, 0 for none.
Future<int?> pickCooldown(BuildContext context, int currentSeconds) {
  var none = currentSeconds <= 0;
  var ms = currentSeconds > 0 ? currentSeconds * 1000 : 300000;
  return showFormSheet<int>(
    context,
    title: 'Wait between runs',
    subtitle: 'A start that comes sooner is skipped.',
    result: () => none
        ? 0
        : ms >= 1000 && ms % 1000 == 0
        ? ms ~/ 1000
        : null,
    whyNot: () => 'Give a whole number of seconds or more',
    build: (context, setState) => [
      ChoiceRow(
        key: const ValueKey('cooldown-none'),
        title: 'No wait',
        subtitle: 'It runs every time it starts',
        selected: none,
        onTap: () => setState(() => none = true),
      ),
      ChoiceRow(
        key: const ValueKey('cooldown-some'),
        title: 'At least',
        selected: !none,
        onTap: () => setState(() => none = false),
      ),
      if (!none)
        DurationInput(
          key: const ValueKey('cooldown-duration'),
          label: 'Wait',
          ms: ms,
          onChanged: (v) => setState(() => ms = v),
        ),
    ],
  );
}
