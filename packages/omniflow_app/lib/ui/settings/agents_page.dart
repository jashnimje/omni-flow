import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../automations/waiting_page.dart' show openWaitingForApproval;
import '../design/design.dart';
import '../home/home_data.dart' show summariesProvider;
import '../shell/links.dart';
import '../shell/shell.dart' show shellControllerProvider;
import 'agent_access.dart';

/// How many automations an agent made that wait for the owner. Null while
/// the list loads.
int? waitingCount(WidgetRef ref) =>
    ref.watch(summariesProvider).value?.where((a) => a.needsApproval).length;

/// Settings, Running it, Agents: what agents may change and how many of
/// their automations wait, in one row.
class AgentsRow extends ConsumerWidget {
  const AgentsRow({super.key, this.divider = true});

  final bool divider;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final access = agentAccessTitle(ref.watch(agentAccessProvider).value);
    final waiting = waitingCount(ref);
    return OmniListRow(
      key: const ValueKey('settings-agents'),
      icon: OmniIcons.agent,
      title: 'Agents',
      subtitle: [
        ?access,
        if (waiting != null)
          waiting == 0 ? 'nothing waiting' : '$waiting waiting for you',
      ].join(' · '),
      value: waiting != null && waiting > 0 ? '$waiting' : null,
      chevron: true,
      divider: divider,
      onTap: () => Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => const AgentsPage())),
    );
  }
}

/// Agents: the access level, and the automations agents made that wait
/// for you.
class AgentsPage extends ConsumerWidget {
  const AgentsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final waiting = waitingCount(ref);
    final summaries = ref.watch(summariesProvider).value ?? const [];
    final one = summaries.where((a) => a.needsApproval).toList();
    return ListPage(
      title: 'Agents',
      children: (context) => [
        Text(
          'Claude and other agents reach OmniFlow through MCP. What they can '
          'change is up to you, and a high-risk automation waits for you.',
          style: OmniText.captionOf(context),
        ),
        const SizedBox(height: OmniSpace.sm),
        const AgentAccessRow(),
        OmniListRow(
          key: const ValueKey('settings-waiting'),
          icon: OmniIcons.automations,
          title: 'Waiting for approval',
          subtitle: switch (waiting) {
            null => '',
            0 => 'Nothing waiting',
            1 => '1 automation',
            final n => '$n automations',
          },
          value: waiting != null && waiting > 0 ? '$waiting' : null,
          chevron: true,
          divider: false,
          onTap: () => one.length == 1
              ? ref
                    .read(shellControllerProvider)
                    .open(ReviewLink(one.single.id))
              : openWaitingForApproval(context),
        ),
      ],
    );
  }
}
