import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../api/engine_calls.dart' show DeviceView;
import '../../api/history_calls.dart';
import '../../api/smart_home_calls.dart';
import '../../state/providers.dart';
import '../design/design.dart';
import '../devices/weather_page.dart';
import '../fun/week_bars.dart';

/// How often the energy card reads `energy.summary` again while shown.
const energyRefresh = Duration(minutes: 1);

/// `energy.summary`, read again every [energyRefresh] and when a device is
/// added or removed. A plug's reading moving does not re-read it: power
/// pushes come every few seconds and the totals barely move between them.
/// Null when the engine has no energy commands, as an older hub.
final energySummaryProvider = FutureProvider.autoDispose<EnergySummary?>((
  ref,
) async {
  ref.listen(
    devicesProvider.select((v) => v.value?.map((d) => d['id']).join(',')),
    (before, now) {
      // Not when the list first loads: that read is this one.
      if (before != null && before != now) ref.invalidateSelf();
    },
  );
  final again = Timer(energyRefresh, ref.invalidateSelf);
  ref.onDispose(again.cancel);
  try {
    final r = await ref
        .watch(engineClientProvider)
        .call(SmartHomeCalls.energySummary, const {});
    return r['ok'] == true ? EnergySummary.of(r) : null;
  } on Object {
    return null;
  }
});

/// Home's weather card and its Energy section, each shown only when there
/// is something to show. On Home the weather sits in front and Energy at
/// the end with the other sections.
class SmartHomeCards extends StatelessWidget {
  const SmartHomeCards({super.key});

  @override
  Widget build(BuildContext context) => const Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [WeatherCard(), HomeEnergySection()],
  );
}

/// Whether [summary] has a plug that reports power.
bool showsEnergy(EnergySummary? summary) =>
    summary != null &&
    summary.devices.any((d) => d.watts != null || d.weekKwh > 0);

/// Home's Energy section: today's kWh across the plugs that report power
/// as its summary, each plug's today inside with the week as bars, and a
/// row to the energy page.
class HomeEnergySection extends ConsumerWidget {
  const HomeEnergySection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summary = ref.watch(energySummaryProvider).value;
    if (!showsEnergy(summary)) return const SizedBox.shrink();
    final s = summary!;
    final muted = OmniPalette.of(context).muted;
    return OmniDisclosure(
      key: const ValueKey('home-energy'),
      storageId: 'home-energy',
      icon: OmniIcons.plug,
      title: 'Energy',
      summary: s.todayLine(),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: OmniSpace.sm),
          child: Semantics(
            label: 'The last 7 days of energy',
            child: WeekBars(runs: _weekTotals(s)),
          ),
        ),
        for (final d in s.devices)
          OmniListRow(
            key: ValueKey('home-energy-${d.id}'),
            title: d.name,
            value: EnergySummary.kwh(d.todayKwh),
            valueColor: muted,
          ),
        OmniListRow(
          key: const ValueKey('home-energy-open'),
          icon: OmniIcons.gauge,
          title: 'See all energy',
          subtitle: 'Each plug, the week and the price',
          chevron: true,
          divider: false,
          onTap: () => Navigator.of(
            context,
          ).push(MaterialPageRoute<void>(builder: (_) => const EnergyPage())),
        ),
      ],
    );
  }
}

/// Each day's total in watt-hours, oldest first, for the bars.
List<int> _weekTotals(EnergySummary s) {
  final days = s.devices.isEmpty ? 0 : s.devices.first.days.length;
  return [
    for (var i = 0; i < days; i++)
      (s.devices.fold(
                0.0,
                (sum, d) => sum + (i < d.days.length ? d.days[i].kwh : 0),
              ) *
              1000)
          .round(),
  ];
}

const _dayLetters = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];

List<String> _labels(List<EnergyDay> days) => [
  for (final d in days)
    switch (DateTime.tryParse(d.date)) {
      final at? => _dayLetters[at.weekday - 1],
      null => '',
    },
];

/// Today's kWh and the last 7 days for one plug, on its device page.
class EnergySection extends ConsumerWidget {
  const EnergySection({super.key, required this.device});

  final DeviceView device;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summary = ref.watch(energySummaryProvider).value;
    final row = summary?.device(device.id);
    if (row == null) return const SizedBox.shrink();
    final bars = [for (final d in row.days) (d.kwh * 1000).round()];
    final cost = summary!.money(row.todayCost);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const OmniSectionHeader('Energy'),
        OmniCard(
          key: ValueKey('energy-section-${device.id}'),
          child: Semantics(
            label:
                '${EnergySummary.kwh(row.todayKwh)} today'
                '${cost == null ? '' : ', $cost'}. '
                '${EnergySummary.kwh(row.weekKwh)} in the last 7 days'
                '${row.watts == null ? '' : '. Using ${row.watts!.round()} watts now'}',
            excludeSemantics: true,
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${EnergySummary.kwh(row.todayKwh)} today',
                        style: OmniText.bodyStrong,
                      ),
                      Text(
                        [
                          ?cost,
                          '${EnergySummary.kwh(row.weekKwh)} this week',
                          if (row.watts != null) '${row.watts!.round()} W now',
                        ].join(' · '),
                        style: OmniText.captionOf(context),
                      ),
                    ],
                  ),
                ),
                WeekBars(
                  runs: bars,
                  height: 40,
                  barWidth: 8,
                  labels: _labels(row.days),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Every plug that reports power, with today and the week, and the price.
class EnergyPage extends ConsumerWidget {
  const EnergyPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final read = ref.watch(energySummaryProvider);
    final summary = read.value;
    return DetailPage(
      key: const ValueKey('energy-page'),
      title: 'Energy',
      state: read.hasValue ? const OmniLoad.data() : const OmniLoad.loading(),
      children: (context) => [
        if (summary == null || summary.devices.isEmpty)
          const OmniEmptyState(
            key: ValueKey('energy-none'),
            icon: OmniIcons.plug,
            title: 'No plug reports its power use yet',
            message:
                'Shelly Plus, Shelly Gen1 and Tuya plugs that measure '
                'power show here once read.',
            compact: true,
          )
        else ...[
          OmniHeroCard(
            title: summary.todayLine(),
            subtitle:
                '${EnergySummary.kwh(summary.weekKwh)} in the last 7 days'
                '${summary.money(summary.weekCost) == null ? '' : ', ${summary.money(summary.weekCost)}'}',
          ),
          const EnergyCostSection(),
          const OmniSectionHeader('By plug'),
          for (final d in summary.devices)
            OmniListRow(
              key: ValueKey('energy-row-${d.id}'),
              icon: OmniIcons.plug,
              title: d.name,
              subtitle: [
                '${EnergySummary.kwh(d.weekKwh)} this week',
                if (d.watts != null) '${d.watts!.round()} W now',
              ].join(' · '),
              value: EnergySummary.kwh(d.todayKwh),
            ),
        ],
        const OmniSectionHeader('Price'),
        OmniListRow(
          key: const ValueKey('energy-price'),
          icon: OmniIcons.edit,
          title: 'Price of one kWh',
          subtitle: summary?.perKwh == null
              ? 'Set it to see what your plugs cost'
              : summary!.money(summary.perKwh),
          chevron: true,
          onTap: () => editEnergyPrice(context, ref, summary),
        ),
      ],
    );
  }
}

/// Asks for the price of one kWh and its money symbol, and saves them.
Future<void> editEnergyPrice(
  BuildContext context,
  WidgetRef ref,
  EnergySummary? summary,
) async {
  final price = TextEditingController(
    text: summary?.perKwh == null ? '' : '${summary!.perKwh}',
  );
  final symbol = TextEditingController(text: summary?.currency ?? '');
  // The fields are read when Save is tapped, before the sheet's exit ends
  // and these go with it.
  final saved = await SheetTemplate.show<({double? value, String money})>(
    context,
    builder: (sheet) => Owning(
      [price, symbol],
      child: SheetTemplate(
        title: 'Price of one kWh',
        primaryLabel: 'Save',
        primaryKey: const ValueKey('energy-price-save'),
        onPrimary: () => Navigator.of(sheet).pop((
          value: double.tryParse(price.text.trim().replaceAll(',', '.')),
          money: symbol.text.trim(),
        )),
        children: (context) => [
          TextField(
            key: const ValueKey('energy-price-value'),
            controller: price,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Price, such as 8.5'),
          ),
          const SizedBox(height: OmniSpace.md),
          TextField(
            key: const ValueKey('energy-price-currency'),
            controller: symbol,
            decoration: const InputDecoration(
              labelText: 'Money symbol, such as ₹ or \$',
            ),
          ),
        ],
      ),
    ),
  );
  if (saved == null) return;
  final (:value, :money) = saved;
  final r = await callEngine(
    ref,
    SmartHomeCalls.energyPriceSet,
    SmartHomeCalls.priceArgs(value, money),
  );
  if (r['ok'] == true) ref.invalidate(energySummaryProvider);
}

/// Whether [d]'s driver reports power.
bool reportsEnergy(DeviceView d) =>
    SmartHomeCalls.energyDrivers.contains(d.driver);

/// `energy.cost` per period, or null when the engine does not answer it.
final energyCostProvider = FutureProvider.autoDispose
    .family<EnergyCostView?, String>((ref, period) async {
      try {
        final r = await ref
            .watch(engineClientProvider)
            .call(HistoryCalls.energyCost, HistoryCalls.energyCostArgs(period));
        return r['ok'] == true ? EnergyCostView.of(r) : null;
      } on Object {
        return null;
      }
    });

const _monthNames = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

/// A period's name in plain words: "Today", "Yesterday", "Mon 30 Nov";
/// "This week", "Last week", "Week of 16 Nov"; "This month", "November",
/// "November 2025".
String energyPeriodName(String period, DateTime start, {DateTime? now}) {
  final n = (now ?? DateTime.now()).toLocal();
  final today = DateTime(n.year, n.month, n.day);
  switch (period) {
    case 'week':
      final monday = DateTime(
        today.year,
        today.month,
        today.day - (today.weekday - 1),
      );
      final weeks = monday.difference(start).inDays ~/ 7;
      if (weeks == 0) return 'This week';
      if (weeks == 1) return 'Last week';
      return 'Week of ${start.day} ${_monthNames[start.month - 1].substring(0, 3)}';
    case 'month':
      if (start.year == today.year && start.month == today.month) {
        return 'This month';
      }
      final name = _monthNames[start.month - 1];
      return start.year == today.year ? name : '$name ${start.year}';
    default:
      final days = today.difference(start).inDays;
      if (days == 0) return 'Today';
      if (days == 1) return 'Yesterday';
      const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
      return '${weekdays[start.weekday - 1]} ${start.day} '
          '${_monthNames[start.month - 1].substring(0, 3)}';
  }
}

String _barLabel(String period, DateTime start) => switch (period) {
  'week' => '${start.day}',
  'month' => _monthNames[start.month - 1].substring(0, 1),
  _ => _dayLetters[start.weekday - 1],
};

/// The Energy page's cost over time: kWh and cost per day, week or month
/// as bars, newest first as rows, from the plugs' daily totals and the
/// price.
class EnergyCostSection extends ConsumerStatefulWidget {
  const EnergyCostSection({super.key});

  @override
  ConsumerState<EnergyCostSection> createState() => _EnergyCostSectionState();
}

class _EnergyCostSectionState extends ConsumerState<EnergyCostSection> {
  var _period = 'day';

  static const _names = {'day': 'Days', 'week': 'Weeks', 'month': 'Months'};

  @override
  Widget build(BuildContext context) {
    final cost = ref.watch(energyCostProvider(_period)).value;
    final muted = OmniPalette.of(context).muted;
    String money(double? v, String currency) =>
        v == null ? '' : '$currency${v.toStringAsFixed(2)}';
    return Column(
      key: const ValueKey('energy-cost'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const OmniSectionHeader('Over time'),
        OmniSegmented<String>(
          key: const ValueKey('energy-cost-period'),
          segments: [
            for (final e in _names.entries)
              OmniSegment(
                e.key,
                e.value,
                key: ValueKey('energy-cost-${e.key}'),
              ),
          ],
          selected: _period,
          onChanged: (p) => setState(() => _period = p),
        ),
        const SizedBox(height: OmniSpace.md),
        if (cost == null)
          const OmniListSkeleton(rows: 2, label: 'Loading energy over time')
        else if (!cost.hasUse)
          Padding(
            key: const ValueKey('energy-cost-none'),
            padding: const EdgeInsets.symmetric(vertical: OmniSpace.md),
            child: Text(
              'Nothing used in this time yet. Totals build up day by day.',
              style: OmniText.captionOf(context),
            ),
          )
        else ...[
          OmniCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  [
                    EnergySummary.kwh(cost.totalKwh),
                    if (cost.totalCost != null)
                      money(cost.totalCost, cost.currency),
                  ].join(', '),
                  key: const ValueKey('energy-cost-total'),
                  style: OmniText.bodyStrong,
                ),
                Text(
                  'Over the last ${cost.points.length} '
                  '${_names[_period]!.toLowerCase()}',
                  style: OmniText.captionOf(context),
                ),
                const SizedBox(height: OmniSpace.md),
                Semantics(
                  label:
                      '${cost.points.length} ${_names[_period]!.toLowerCase()} '
                      'of energy, the most ${EnergySummary.kwh(cost.points.map((p) => p.kwh).reduce((a, b) => a > b ? a : b))}',
                  excludeSemantics: true,
                  child: WeekBars(
                    runs: [
                      for (final p in cost.points)
                        ((cost.totalCost == null ? p.kwh : p.cost ?? 0) * 100)
                            .round(),
                    ],
                    height: 96,
                    barWidth: 12,
                    labels: [
                      for (final p in cost.points) _barLabel(_period, p.start),
                    ],
                  ),
                ),
              ],
            ),
          ),
          for (final (i, p) in cost.points.reversed.take(6).indexed)
            OmniListRow(
              key: ValueKey('energy-cost-row-$i'),
              title: energyPeriodName(_period, p.start),
              subtitle: EnergySummary.kwh(p.kwh),
              value: p.cost == null ? null : money(p.cost, cost.currency),
              valueColor: muted,
              divider: i < 5,
            ),
        ],
      ],
    );
  }
}
