import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../api/engine_calls.dart';
import '../../state/clock.dart';
import '../../state/device_features.dart';
import '../../state/providers.dart';
import '../add/room_field.dart';
import '../design/design.dart';
import 'usb_board.dart';
import 'add_pin_page.dart';
import 'board_extras.dart';
import 'board_maps.dart' show boardMapFor;
import 'board_pins.dart';
import '../make/make_screen.dart' show lastBoardProvider;
import '../tools/samples_page.dart' show SamplesPage;
import '../tools/serial_ports_page.dart' show SerialPortsPage;
import '../tools/tools_page.dart' show PinoutPage, PinoutsPage;

import 'package:material_symbols_icons/symbols.dart';

/// Saves [pins] as the whole pin set of board [id] and reloads the devices.
/// [quiet] leaves a refusal for the caller to show inline.
Future<Reply<PinsSaved>> saveBoardPins(
  WidgetRef ref,
  String id,
  Json pins, {
  bool quiet = false,
}) async {
  final devices = ref.read(devicesProvider.notifier);
  final api = quiet
      ? EngineApi(ref.read(engineClientProvider))
      : ref.read(engineApiProvider);
  final reply = await api.saveBoardPins(id, pins);
  await devices.refresh();
  if (reply.value?.provisionError case final error?) {
    showMessage(
      'Saved. The board is not answering, so it is set up when it answers: '
      '$error',
    );
  }
  return reply;
}

/// 5.1 Board page: what the board is and whether it answers, its pins with
/// their live values or a switch, and its extras.
class BoardPage extends ConsumerStatefulWidget {
  const BoardPage({super.key, required this.id});

  final String id;

  @override
  ConsumerState<BoardPage> createState() => _BoardPageState();
}

class _BoardPageState extends ConsumerState<BoardPage> {
  Reply<BoardInfo>? _info;
  var _warnings = const <String>[];

  @override
  void initState() {
    super.initState();
    unawaited(_describe());
    // Make offers to carry on with the board opened last.
    Future.microtask(() {
      if (mounted) ref.read(lastBoardProvider.notifier).set(widget.id);
    });
  }

  /// Quiet: an offline board is a state of this page, not a snackbar.
  Future<void> _describe() async {
    final reply = await EngineApi(ref.read(engineClientProvider))
        .boardDescribe(widget.id);
    if (!mounted) return;
    setState(() {
      _info = reply;
      _warnings = reply.value?.warnings ?? const [];
    });
  }

  Json? get _device => ref
      .watch(devicesProvider)
      .value
      ?.where((d) => d['id'] == widget.id)
      .firstOrNull;

  Future<void> _addPin() async {
    final added = await Navigator.of(context).push<PinsSaved>(
      MaterialPageRoute(builder: (_) => AddPinPage(id: widget.id)),
    );
    if (added != null && mounted) {
      setState(() => _warnings = added.warnings);
      unawaited(_describe());
    }
  }

  Future<void> _pinSheet(Json device, NamedPin pin) async {
    final remove = await SheetTemplate.show<bool>(
      context,
      builder: (context) => SheetTemplate(
        title: pin.label,
        subtitle: pin.description,
        primaryLabel: 'Remove this pin',
        primaryKey: const ValueKey('pin-remove'),
        destructive: true,
        onPrimary: () => Navigator.of(context).pop(true),
        children: (_) => const [],
      ),
    );
    if (remove != true || !mounted) return;
    final ok = await confirm(
      context,
      title: 'Remove ${pin.label}?',
      body:
          'Automations that use it stop working, and the board stops using '
          'GPIO ${pin.pin}. You can add it again later.',
      action: 'Remove',
      destructive: true,
    );
    if (!ok || !mounted) return;
    final saved = await saveBoardPins(
      ref,
      widget.id,
      NamedPin.rawOf(device)..remove(pin.name),
    );
    if (saved.value case final s? when mounted) {
      setState(() => _warnings = s.warnings);
    }
  }

  Future<void> _more(Json device) async {
    final usb = ref.read(deviceFeaturesProvider).usbBoards;
    final choice = await showPickerSheet<String>(
      context,
      title: '${device['name'] ?? widget.id}',
      sections: [
        PickerSection([
          const PickerItem(
            key: ValueKey('board-organize'),
            value: 'organize',
            icon: OmniIcons.edit,
            title: 'Name and room',
          ),
          if (usb)
            const PickerItem(
              key: ValueKey('board-usb'),
              value: 'usb',
              icon: OmniIcons.wifi,
              title: 'Wi-Fi and name, over USB',
              subtitle: 'Plug it into this phone',
            ),
          const PickerItem(
            key: ValueKey('board-remove'),
            value: 'remove',
            icon: OmniIcons.delete,
            title: 'Remove this board',
          ),
        ]),
      ],
    );
    if (!mounted) return;
    switch (choice) {
      case 'organize':
        await showOrganizeSheet(context, device);
      case 'usb':
        await showUsbBoardSheet(context, node: device['stableId'] as String?);
      case 'remove':
        await _remove(device);
    }
  }

  Future<void> _remove(Json device) async {
    final ok = await confirm(
      context,
      title: 'Remove ${device['name'] ?? widget.id}?',
      body:
          'Automations that use its pins stop working until it is added '
          'again. The board itself keeps its Wi-Fi and pins.',
      action: 'Remove',
      destructive: true,
    );
    if (!ok || !mounted) return;
    final devices = ref.read(devicesProvider.notifier);
    final navigator = Navigator.of(context);
    final reply = await ref.read(engineApiProvider).removeDevice(widget.id);
    if (!reply.ok) return;
    await devices.refresh();
    navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final devices = ref.watch(devicesProvider);
    final device = _device;
    if (device == null) {
      return DetailPage(
        title: 'Board',
        state: OmniLoad.of(
          devices,
          isEmpty: (_) => true,
          onRetry: () => ref.invalidate(devicesProvider),
          error: 'The devices did not load.',
        ),
        notFound: const OmniEmptyState(
          icon: OmniIcons.board,
          title: 'This board is not here any more',
          message: 'It may have been removed.',
        ),
        children: (_) => const [],
      );
    }
    final info = _info?.value;
    final failed = _info != null && !_info!.ok;
    // A battery board in deep sleep is asleep, not missing: it wakes on its
    // own, reports and sleeps again.
    final asleep = device['asleep'] == true;
    final wakesAt = DateTime.tryParse('${device['wakesAt']}');
    final online =
        asleep || (device['online'] != false && (info?.live ?? !failed));
    final pins = NamedPin.ofDevice(device);
    final state = DeviceView(device).state;
    return RefreshIndicator(
      onRefresh: _describe,
      child: DetailPage(
        key: const ValueKey('board-page'),
        title: '${device['name'] ?? widget.id}',
        actions: [
          OmniIconAction(
            key: const ValueKey('board-more'),
            icon: OmniIcons.more,
            label: 'More for this board',
            onPressed: () => _more(device),
          ),
        ],
        // The board's state is a line inside the hero, there from the
        // first frame, so nothing below moves when the board answers.
        hero: OmniHeroCard(
          key: const ValueKey('board-hero'),
          tone: online ? HeroTone.accent : HeroTone.problem,
          title:
              '${boardTypeLabel(info?.board)} · ${asleep
                  ? 'asleep'
                  : _info == null
                  ? 'reading'
                  : online
                  ? 'online'
                  : 'not answering'}',
          subtitle: [
            ?info?.node ?? device['stableId'] as String?,
            ?device['host'] as String?,
          ].join(' · '),
          child: _StatusLine(
            key: ValueKey(
              asleep
                  ? 'board-asleep'
                  : info == null && !failed
                  ? 'board-reading'
                  : failed
                  ? 'board-offline'
                  : !info!.live
                  ? 'board-stale'
                  : 'board-answering',
            ),
            tone: online ? HeroTone.accent : HeroTone.problem,
            text: asleep
                ? 'Asleep to save its battery. It wakes'
                      '${wakesAt == null ? '' : ' at ${timeOfDayText(ref.watch(hour12Provider), wakesAt.toLocal())}'}'
                      ', reports and sleeps again'
                : info == null && !failed
                ? 'Asking the board what it runs'
                : failed
                ? 'Check it has power and is on the same Wi-Fi'
                : !info!.live
                ? 'Showing what it said'
                      '${info.seenAt == null ? '' : ' at ${timeOfDayText(ref.watch(hour12Provider), info.seenAt!)}'}'
                : 'Running OmniFlow'
                      '${info.firmware == null ? '' : ', firmware ${info.firmware}'}',
            action: asleep
                ? null
                : info == null && !failed
                ? 'Reading'
                : failed || !info!.live
                ? 'Try again'
                : 'Read again',
            onRetry: asleep || (info == null && !failed) ? null : _describe,
          ),
        ),
        children: (context) => [
          for (final w in _warnings)
            OmniBanner.warning(w, key: ValueKey('pin-warning-$w')),
          // With no pins the empty state carries the one Add button.
          OmniSectionHeader(
            'Parts',
            actionLabel: pins.isEmpty ? null : 'Add',
            onAction: pins.isEmpty ? null : _addPin,
          ),
          if (pins.isEmpty)
            OmniEmptyState(
              key: const ValueKey('pins-empty'),
              icon: OmniIcons.board,
              title: 'Nothing wired yet',
              message:
                  'Add the button, relay or sensor you wired to it, and it '
                  'shows up here and in automations.',
              padding: const EdgeInsets.symmetric(vertical: OmniSpace.lg),
              action: OmniButton.ghost(
                key: const ValueKey('board-add-part'),
                label: 'Add a sensor or button',
                icon: OmniIcons.add,
                onPressed: _addPin,
              ),
            )
          else
            for (final p in pins)
              OmniListRow(
                key: ValueKey('pin-${p.name}'),
                icon: p.icon,
                title: p.label,
                subtitle: p.description,
                value: p.valueIn(state),
                valueColor: p.valueIn(state) == '-'
                    ? OmniPalette.of(context).muted
                    : null,
                trailing: p.mode == 'out'
                    ? Semantics(
                        label: p.label,
                        child: Switch(
                          key: ValueKey('pin-switch-${p.name}'),
                          value: state[p.name] == true,
                          onChanged: (v) => ref.read(engineApiProvider).invoke(
                            widget.id,
                            p.name,
                            {'value': v},
                          ),
                        ),
                      )
                    : null,
                onTap: () => _pinSheet(device, p),
              ),
          const OmniSectionHeader('For this board'),
          OmniListRow(
            key: const ValueKey('board-pinout'),
            icon: Symbols.memory_rounded,
            title: 'Pinout',
            subtitle: switch (boardMapFor(info?.board)) {
              final map? => 'Every pin of the ${map.name}, seen from above',
              null => 'Find your board among the pinouts',
            },
            chevron: true,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => switch (boardMapFor(info?.board)) {
                  final map? => PinoutPage(map: map),
                  null => const PinoutsPage(),
                },
              ),
            ),
          ),
          OmniListRow(
            key: const ValueKey('board-terminal'),
            icon: OmniIcons.terminal,
            title: 'Serial terminal',
            subtitle: 'What it prints, with it plugged in over USB',
            chevron: true,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) =>
                    SerialPortsPage(board: '${device['name'] ?? widget.id}'),
              ),
            ),
          ),
          OmniListRow(
            key: const ValueKey('board-samples'),
            icon: Symbols.code_rounded,
            title: 'Sample programs',
            subtitle: 'Programs to try on it, with their wiring',
            chevron: true,
            divider: false,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const SamplesPage()),
            ),
          ),
          if (_readings(state) case final readings
              when readings.isNotEmpty) ...[
            const OmniSectionHeader('Readings'),
            for (final (key, label, value) in readings)
              OmniListRow(
                key: ValueKey('reading-$key'),
                icon: OmniIcons.board,
                title: label,
                value: value,
              ),
          ],
          if (info != null && info.periphTypes.isNotEmpty) ...[
            const OmniSectionHeader('Extras'),
            for (final type in _extraTypes(info))
              OmniListRow(
                key: ValueKey('extra-$type'),
                icon: BoardExtras.icon(type),
                title: BoardExtras.title(type),
                subtitle: _extraLine(info, type),
                chevron: true,
                onTap: () async {
                  final changed = await SheetTemplate.show<bool>(
                    context,
                    builder: (_) =>
                        ExtraSheet(boardId: widget.id, type: type, info: info),
                  );
                  if (changed == true && mounted) unawaited(_describe());
                },
              ),
          ],
        ],
      ),
    );
  }

  /// What each sensor reads, as the engine keeps it in the board's state
  /// (`bme280_temperature`), with the reading's unit.
  static const _sensorReadings = {
    'dht22': ['temperature', 'humidity'],
    'ds18b20': ['temperature'],
    'bme280': ['temperature', 'humidity', 'pressure'],
    'sht3x': ['temperature', 'humidity'],
    'aht20': ['temperature', 'humidity'],
    'bh1750': ['lux'],
  };
  static const _units = {
    'temperature': '°C',
    'humidity': '%',
    'pressure': 'hPa',
    'lux': 'lx',
  };

  /// The sensor readings in [state], as key, label and value with its unit.
  static List<(String, String, String)> _readings(Map<String, Object?> state) =>
      [
        for (final MapEntry(key: type, value: names) in _sensorReadings.entries)
          for (final name in names)
            if (state['${type}_$name'] case final num value)
              (
                '${type}_$name',
                '${name[0].toUpperCase()}${name.substring(1)} · '
                    '${type.toUpperCase()}',
                '$value ${_units[name]}',
              ),
      ];

  /// IR, RF, then one NFC reader row: the type set now, or the first the
  /// firmware knows.
  static List<String> _extraTypes(BoardInfo info) {
    final known = info.periphTypes;
    final nfcSet = info.periph
        .map((p) => p.type)
        .where((t) => t == BoardExtras.rc522 || t == BoardExtras.pn532)
        .firstOrNull;
    return [
      if (known.contains(BoardExtras.ir)) BoardExtras.ir,
      if (known.contains(BoardExtras.rf)) BoardExtras.rf,
      if (nfcSet != null)
        nfcSet
      else if (known.contains(BoardExtras.rc522))
        BoardExtras.rc522
      else if (known.contains(BoardExtras.pn532))
        BoardExtras.pn532,
    ];
  }

  static String _extraLine(BoardInfo info, String type) {
    final set = info.periph.where((p) => p.type == type).firstOrNull;
    final chip = BoardExtras.chip(type);
    if (set == null) {
      return [if (chip.isNotEmpty) chip, 'not set'].join(' · ');
    }
    final pins = set.pins.length == 1
        ? 'GPIO ${set.pins.values.single}'
        : set.pins.entries.map((e) => '${e.key} ${e.value}').join(', ');
    return [if (chip.isNotEmpty) chip, pins, BoardExtras.job(type)].join(' · ');
  }
}

/// The board's state in the hero: what it runs, or why it is not
/// answering, with the button that asks it again. The button is there
/// from the first frame and the words keep two lines, so the page holds
/// its place when the board's answer comes in.
class _StatusLine extends StatelessWidget {
  const _StatusLine({
    super.key,
    required this.text,
    required this.tone,
    required this.action,
    this.onRetry,
  });

  final String text;
  final HeroTone tone;

  /// The button's word: Try again, Read again, or Reading while it asks.
  final String? action;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final palette = OmniPalette.of(context);
    final colour = tone == HeroTone.problem
        ? palette.bad
        : palette.onAccentSoft;
    final style = OmniText.caption.copyWith(color: colour);
    final twoLines =
        MediaQuery.textScalerOf(context).scale(style.fontSize!) *
        (style.height ?? 1.43) *
        2;
    return ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: twoLines > OmniSpace.target ? twoLines : OmniSpace.target,
      ),
      child: Row(
        children: [
          Expanded(child: Text(text, style: style)),
          if (action case final label?)
            TextButton(
              key: const ValueKey('board-retry'),
              onPressed: onRetry,
              child: Text(label),
            ),
        ],
      ),
    );
  }
}
