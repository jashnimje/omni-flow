import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../api/security_calls.dart';
import '../../state/providers.dart';
import '../design/design.dart';
import '../settings/security_page.dart';

/// What the Security chip says and what one tap does, for [s].
({String label, String hint, bool arms, StatusKind? dot}) securityChipWords(
  SecurityStatus s,
) => switch (s) {
  SecurityStatus(alarm: true) => (
    label: 'Alarm going off',
    hint: 'Disarms it',
    arms: false,
    dot: StatusKind.problem,
  ),
  SecurityStatus(waiting: true) => (
    label: 'Security: disarm now',
    hint: 'Disarms it',
    arms: false,
    dot: StatusKind.problem,
  ),
  SecurityStatus(arming: true) => (
    label: 'Security: arming',
    hint: 'Stops arming',
    arms: false,
    dot: null,
  ),
  SecurityStatus(disarmed: true) => (
    label: 'Security: off',
    hint: 'Arms away',
    arms: true,
    dot: null,
  ),
  _ => (
    label: s.mode == 'home' ? 'Security: armed at home' : 'Security: armed',
    hint: 'Disarms it',
    arms: false,
    dot: null,
  ),
};

/// Home's Security chip: the state in words, and one tap to arm away or
/// to disarm. A long press opens Security setup. It shows once a sensor
/// counts, so a home without security has no chip.
class SecurityChip extends ConsumerStatefulWidget {
  const SecurityChip({super.key});

  @override
  ConsumerState<SecurityChip> createState() => _SecurityChipState();
}

class _SecurityChipState extends ConsumerState<SecurityChip> {
  var _busy = false;

  Future<void> _toggle(SecurityStatus s) async {
    final words = securityChipWords(s);
    setState(() => _busy = true);
    final api = ref.read(securityApiProvider);
    final r = words.arms ? await api.arm('away') : await api.disarm();
    if (!mounted) return;
    setState(() => _busy = false);
    if (r['ok'] != true) {
      showMessage(errorMessage(r));
    } else {
      showMessage(
        words.arms
            ? s.exitDelaySeconds > 0
                  ? 'Arming away. ${s.exitDelaySeconds} s to leave'
                  : 'Armed away'
            : 'Security is off',
      );
    }
    await ref.read(securityProvider.notifier).refresh();
  }

  void _open() =>
      Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => const SecurityPage()));

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(securityProvider).value;
    if (s == null || s.sensors.isEmpty) return const SizedBox.shrink();
    final words = securityChipWords(s);
    return Semantics(
      container: true,
      hint: words.hint,
      onLongPressHint: 'Opens security setup',
      onLongPress: _open,
      child: GestureDetector(
        onLongPress: _open,
        child: OmniFilterChip(
          key: const ValueKey('chip-security'),
          label: words.label,
          icon: OmniIcons.permissions,
          dot: words.dot,
          selected: !s.disarmed && words.dot == null,
          onTap: _busy ? null : () => _toggle(s),
        ),
      ),
    );
  }
}
