import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:omniflow_engine/omniflow_engine.dart' show clockWords;

import '../../../api/network_calls.dart';
import '../../../state/clock.dart';
import '../../../state/providers.dart';
import '../../../tools/terminal/terminal_text.dart' show PlotData;
import '../../automations/dialogs.dart' show whenText;
import '../../design/design.dart';
import '../plotter.dart';
import 'network_providers.dart';

/// The internet speed: latency, download and upload, with the history of
/// every test as a chart. It runs only when you tap, or on the schedule you
/// set.
class SpeedTestPage extends ConsumerStatefulWidget {
  const SpeedTestPage({super.key});

  @override
  ConsumerState<SpeedTestPage> createState() => _SpeedTestPageState();
}

/// The schedules offered, as `HH:MM`, or null for none.
const _schedules = <String?>[null, '03:00', '07:00', '19:00'];

class _SpeedTestPageState extends ConsumerState<SpeedTestPage> {
  List<SpeedRun>? _runs;
  String? _server;
  String? _schedule;
  String? _stage;
  var _running = false;
  String? _error;
  StreamSubscription<Map<String, Object?>>? _events;

  @override
  void initState() {
    super.initState();
    _events = ref.read(engineClientProvider).events.listen((e) {
      if (e['event'] == NetworkCalls.speedStage && mounted) {
        setState(() => _stage = '${e['stage']}');
      }
    });
    _load();
  }

  @override
  void dispose() {
    _events?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final client = ref.read(engineClientProvider);
    final h = await client.call(NetworkCalls.speedHistory, {'limit': 30});
    final s = await client.call(NetworkCalls.settings);
    if (!mounted) return;
    setState(() {
      _error = h['ok'] == true ? null : 'The speed tests did not load.';
      _runs = [
        for (final r in (h['results'] as List?) ?? const [])
          if (r is Map) SpeedRun(Map<String, Object?>.from(r)),
      ];
      _server = h['server'] as String?;
      final schedule = s['speedSchedule'];
      _schedule = schedule is Map ? schedule['at'] as String? : null;
    });
  }

  Future<void> _run() async {
    setState(() {
      _running = true;
      _stage = null;
    });
    final r = await callEngine(ref, NetworkCalls.speed);
    if (!mounted) return;
    setState(() => _running = false);
    if (r['ok'] == true) await _load();
  }

  String _scheduleWords(String? at) => at == null
      ? 'Only when I tap'
      : 'Every day at ${clockWords(at, hour12: ref.read(hour12Provider))}';

  Future<void> _pickSchedule() async {
    final picked = await showPickerSheet<String>(
      context,
      title: 'Run a speed test',
      selected: _schedule ?? 'off',
      sections: [
        PickerSection([
          for (final at in _schedules)
            PickerItem(
              key: ValueKey('speed-schedule-${at ?? 'off'}'),
              value: at ?? 'off',
              title: _scheduleWords(at),
            ),
        ]),
      ],
    );
    if (picked == null) return;
    final at = picked == 'off' ? null : picked;
    final r = await callEngine(ref, NetworkCalls.setSchedule, {'at': ?at});
    if (r['ok'] == true && mounted) setState(() => _schedule = at);
  }

  @override
  Widget build(BuildContext context) {
    final runs = _runs;
    final last = runs == null || runs.isEmpty ? null : runs.last;
    final hour12 = ref.watch(hour12Provider);
    // The chart spreads the tests shown across its width.
    final plot = PlotData(maxPoints: (runs?.length ?? 0).clamp(2, 30))
      ..series['Download'] = [
        for (final r in runs ?? <SpeedRun>[]) r.downloadMbps,
      ]
      ..series['Upload'] = [for (final r in runs ?? <SpeedRun>[]) r.uploadMbps];
    if (runs == null || runs.isEmpty) plot.series.clear();
    return DetailPage(
      title: 'Speed test',
      state: runs == null
          ? const OmniLoad.loading()
          : OmniLoad.data(error: _error, onRetry: _load),
      hero: OmniHeroCard(
        key: const ValueKey('speed-hero'),
        title: last == null ? 'No test yet' : speedWords(last.downloadMbps),
        subtitle: last == null
            ? 'Tap below to measure your internet'
            : 'Download. Upload ${speedWords(last.uploadMbps)}, latency '
                  '${last.latencyMs.round()} ms',
        footer: last?.at == null
            ? null
            : 'Measured ${whenText(last!.at!, hour12: hour12)}',
        icon: NetIcons.speed,
      ),
      bottom: OmniActionBar(
        primary: OmniButton(
          key: const ValueKey('speed-run'),
          label: _running
              ? switch (_stage) {
                  'download' => 'Measuring download',
                  'upload' => 'Measuring upload',
                  _ => 'Measuring latency',
                }
              : 'Run a speed test',
          icon: NetIcons.speed,
          onPressed: _running ? null : _run,
        ),
      ),
      children: (context) => [
        if (_running) ...[
          const OmniProgressBar(semanticLabel: 'Measuring'),
          const SizedBox(height: OmniSpace.md),
        ],
        Text(
          'A test downloads and uploads about 70 MB, so on mobile data it '
          'counts against your plan.',
          style: OmniText.captionOf(context),
        ),
        const OmniSectionHeader('History'),
        Plotter(data: plot, height: 200),
        for (final (i, r) in (runs ?? <SpeedRun>[]).reversed.take(10).indexed)
          OmniListRow(
            key: ValueKey('speed-run-$i'),
            icon: NetIcons.speed,
            title:
                '${speedWords(r.downloadMbps)} down, '
                '${speedWords(r.uploadMbps)} up',
            subtitle: [
              if (r.at != null) whenText(r.at!, hour12: hour12),
              'latency ${r.latencyMs.round()} ms, jitter '
                  '${r.jitterMs.round()} ms',
            ].join(', '),
            divider: i < (runs!.length.clamp(0, 10)) - 1,
          ),
      ],
      sections: (context) => [
        OmniDisclosure(
          icon: OmniIcons.tune,
          title: 'Options',
          summary: _scheduleWords(_schedule),
          storageId: 'speed-options',
          children: [
            OmniListRow(
              key: const ValueKey('speed-schedule'),
              icon: OmniIcons.time,
              title: 'When it runs',
              subtitle: _scheduleWords(_schedule),
              chevron: true,
              onTap: _pickSchedule,
            ),
            OmniListRow(
              title: 'Test server',
              subtitle: _server ?? '',
              subtitleLines: 2,
              divider: false,
            ),
          ],
        ),
      ],
    );
  }
}
