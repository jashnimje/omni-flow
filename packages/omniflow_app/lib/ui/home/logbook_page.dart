import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../api/history_calls.dart';
import '../../state/clock.dart' show hour12Provider;
import '../../state/providers.dart';
import '../design/design.dart';
import '../devices/device_text.dart' show clock;

/// A logbook filter: its label and the kinds it shows.
typedef LogbookFilter = ({String label, List<String> kinds});

/// The filter chips, in order. The first shows everything.
const logbookFilters = <LogbookFilter>[
  (label: 'All', kinds: []),
  (label: 'Devices', kinds: ['device']),
  (label: 'Automations', kinds: ['automation']),
  (label: 'People', kinds: ['person']),
  (label: 'Modes and security', kinds: ['mode', 'security']),
];

/// "Today", "Yesterday", or the weekday and date, for a day's heading.
String logbookDay(DateTime at, {DateTime? now}) {
  final day = DateTime(at.year, at.month, at.day);
  final n = (now ?? DateTime.now()).toLocal();
  final days = DateTime(n.year, n.month, n.day).difference(day).inDays;
  if (days == 0) return 'Today';
  if (days == 1) return 'Yesterday';
  const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${weekdays[at.weekday - 1]} ${at.day} ${months[at.month - 1]}';
}

IconData _iconOf(String kind) => switch (kind) {
  'device' => OmniIcons.device,
  'automation' => OmniIcons.automations,
  'person' => OmniIcons.person,
  'mode' => OmniIcons.home,
  'security' => OmniIcons.permissions,
  _ => OmniIcons.history,
};

/// The home logbook: one timeline, newest first, of devices changing,
/// automations running, people coming and going, and the house and
/// security modes changing, in plain words, with a filter per kind and
/// Earlier for the days before.
class LogbookPage extends ConsumerStatefulWidget {
  const LogbookPage({super.key, this.device});

  /// Only this device's entries, when given.
  final String? device;

  @override
  ConsumerState<LogbookPage> createState() => _LogbookPageState();
}

class _LogbookPageState extends ConsumerState<LogbookPage> {
  var _filter = 0;
  List<LogbookEntry>? _entries;
  LogbookCursor? _next;
  String? _error;
  var _reading = false;

  /// How many entries one read asks for.
  static const page = 50;

  @override
  void initState() {
    super.initState();
    _read(again: true);
  }

  Future<void> _read({required bool again}) async {
    if (_reading && !again) return;
    _reading = true;
    final filter = _filter;
    final r = await callEngine(
      ref,
      HistoryCalls.logbookList,
      HistoryCalls.logbookArgs(
        kinds: logbookFilters[filter].kinds,
        device: widget.device,
        next: again ? null : _next,
        limit: page,
      ),
    );
    _reading = false;
    if (!mounted || filter != _filter) return;
    if (r['ok'] != true) {
      setState(() => _error = 'The logbook did not load.');
      return;
    }
    final got = LogbookRead.of(r);
    setState(() {
      _error = null;
      _entries = [if (!again) ...?_entries, ...got.entries];
      _next = got.next;
    });
  }

  void _pick(int i) {
    if (i == _filter) return;
    setState(() {
      _filter = i;
      _entries = null;
      _next = null;
    });
    _read(again: true);
  }

  @override
  Widget build(BuildContext context) {
    final entries = _entries;
    final hour12 = ref.watch(hour12Provider);
    final palette = OmniPalette.of(context);
    return ListPage(
      key: const ValueKey('logbook-page'),
      title: 'Logbook',
      filters: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final (i, f) in logbookFilters.indexed)
              Padding(
                padding: const EdgeInsetsDirectional.only(end: OmniSpace.sm),
                child: OmniFilterChip(
                  key: ValueKey('logbook-filter-$i'),
                  label: f.label,
                  selected: i == _filter,
                  onTap: () => _pick(i),
                ),
              ),
          ],
        ),
      ),
      state: _error != null && entries == null
          ? OmniLoad.error(_error!, () => _read(again: true))
          : entries == null
          ? const OmniLoad.loading()
          : entries.isEmpty
          ? const OmniLoad.empty()
          : OmniLoad.data(error: _error, onRetry: () => _read(again: false)),
      empty: OmniEmptyState(
        key: const ValueKey('logbook-empty'),
        icon: OmniIcons.history,
        title: _filter == 0 ? 'Nothing has happened yet' : 'Nothing here yet',
        message: 'What changes, runs and who comes and goes shows here.',
        compact: _filter != 0,
      ),
      children: (context) {
        final rows = <Widget>[];
        String? day;
        final list = entries ?? const <LogbookEntry>[];
        for (final (i, e) in list.indexed) {
          final heading = logbookDay(e.at);
          if (heading != day) {
            day = heading;
            rows.add(OmniSectionHeader(heading));
          }
          rows.add(
            OmniListRow(
              key: ValueKey('logbook-$i'),
              icon: _iconOf(e.kind),
              title: e.title,
              subtitle: e.text,
              subtitleLines: 2,
              value: clock(e.at, hour12: hour12),
              valueColor: e.failed ? palette.bad : palette.muted,
              dot: e.failed ? StatusKind.problem : null,
              semanticLabel:
                  '${e.title}, ${e.text}, ${clock(e.at, hour12: hour12)}',
            ),
          );
        }
        if (_next != null) {
          rows.add(
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                key: const ValueKey('logbook-earlier'),
                onPressed: () => _read(again: false),
                child: const Text('Earlier'),
              ),
            ),
          );
        }
        return rows;
      },
    );
  }
}
