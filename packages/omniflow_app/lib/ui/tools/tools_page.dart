import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../boards/board_maps.dart';
import '../boards/firmware_sheet.dart';
import '../design/design.dart';
import 'ble_scanner_page.dart';
import 'calc/calculators_page.dart';
import 'samples_page.dart';
import 'serial_ports_page.dart';
import 'tool_providers.dart';

/// Everything for wiring, flashing, watching and debugging a board: the
/// serial terminal, the Bluetooth scanner, the sample programs, the
/// calculators and the board pinouts.
class MakerToolsPage extends ConsumerWidget {
  const MakerToolsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final route = ref.watch(flashRouteProvider);
    void push(Widget page) =>
        Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => page));
    return ListPage(
      title: 'Maker tools',
      children: (context) => [
        Text(
          'For the boards you build: see what they print, find them over '
          'Bluetooth, and put a ready-made program on one.',
          style: OmniText.captionOf(context),
        ),
        const OmniSectionHeader('Talk to a board'),
        OmniListRow(
          key: const ValueKey('tools-terminal'),
          icon: OmniIcons.terminal,
          title: 'Serial terminal',
          subtitle: route == FlashRoute.none
              ? 'Not on an iPhone: it has no serial port for apps'
              : 'A board on USB or Bluetooth serial',
          chevron: route != FlashRoute.none,
          onTap: route == FlashRoute.none
              ? null
              : () => push(const SerialPortsPage()),
        ),
        OmniListRow(
          key: const ValueKey('tools-ble'),
          icon: OmniIcons.bluetooth,
          title: 'Bluetooth scanner',
          subtitle: 'Devices and beacons in reach, and BLE boards',
          chevron: true,
          onTap: () => push(const BleScannerPage()),
        ),
        const OmniSectionHeader('Programs'),
        OmniListRow(
          key: const ValueKey('tools-samples'),
          icon: Symbols.code_rounded,
          title: 'Sample programs',
          subtitle: '30 to try, with parts and wiring',
          chevron: true,
          onTap: () => push(const SamplesPage()),
        ),
        OmniListRow(
          key: const ValueKey('tools-firmware'),
          icon: OmniIcons.board,
          title: 'Put OmniFlow on a board',
          subtitle: 'Or write your own firmware file',
          chevron: true,
          onTap: route == FlashRoute.none
              ? null
              : () => showFirmwareSheet(context),
        ),
        const OmniSectionHeader('Look things up'),
        OmniListRow(
          key: const ValueKey('tools-calc'),
          icon: Symbols.calculate_rounded,
          title: 'Calculators',
          subtitle: 'Resistors, LEDs, dividers, batteries',
          chevron: true,
          onTap: () => push(const CalculatorsPage()),
        ),
        OmniListRow(
          key: const ValueKey('tools-pinouts'),
          icon: Symbols.memory_rounded,
          title: 'Board pinouts',
          subtitle: 'Every pin of ${pinoutBoards.length} boards',
          chevron: true,
          divider: false,
          onTap: () => push(const PinoutsPage()),
        ),
      ],
    );
  }
}

/// The boards the pinouts show, in the order a maker meets them.
final pinoutBoards = [
  esp32DevKitC,
  esp32S3DevKitC1,
  esp32C3DevKitM1,
  nodeMcu,
  d1Mini,
  picoW,
  pico2W,
  arduinoUno,
  arduinoNano,
];

class PinoutsPage extends StatelessWidget {
  const PinoutsPage({super.key});

  @override
  Widget build(BuildContext context) => ListPage(
    title: 'Board pinouts',
    children: (context) => [
      for (final (i, map) in pinoutBoards.indexed)
        OmniListRow(
          key: ValueKey('pinout-${map.id}'),
          icon: OmniIcons.board,
          title: map.name,
          subtitle:
              '${map.gpios.length} GPIOs, ${map.is3v3 ? '3.3 V' : '5 V'} logic',
          chevron: true,
          divider: i < pinoutBoards.length - 1,
          onTap: () => Navigator.of(
            context,
          ).push(MaterialPageRoute<void>(builder: (_) => PinoutPage(map: map))),
        ),
    ],
  );
}

/// One board's headers, side by side as seen from above, with power,
/// ground and the pins to keep free marked.
class PinoutPage extends StatelessWidget {
  const PinoutPage({super.key, required this.map});

  final BoardMap map;

  @override
  Widget build(BuildContext context) {
    final palette = OmniPalette.of(context);
    Widget pin(HeaderPin p, {required bool left}) {
      if (p.isGap) return const SizedBox(height: OmniSpace.md);
      final (colour, note) = switch (p.kind) {
        HeaderUse.ground => (palette.muted, 'ground'),
        HeaderUse.fiveVolt => (palette.bad, '5 V'),
        HeaderUse.threeVolt => (palette.warn, '3.3 V'),
        HeaderUse.gpio when map.avoid.contains(p.gpio) => (
          palette.muted,
          'keep free',
        ),
        HeaderUse.gpio => (palette.accent, 'GPIO ${p.gpio}'),
        HeaderUse.other => (palette.muted, ''),
      };
      final label = Text(
        p.label,
        style: OmniText.bodyStrong,
        textAlign: left ? TextAlign.right : TextAlign.left,
      );
      final dot = Container(
        width: 14,
        height: 14,
        decoration: BoxDecoration(color: colour, shape: BoxShape.circle),
      );
      final side = Text(
        note,
        style: OmniText.labelMedium.copyWith(color: palette.muted),
        textAlign: left ? TextAlign.right : TextAlign.left,
      );
      return Semantics(
        label:
            '${left ? 'Left' : 'Right'} pin ${p.number}, ${p.label}'
            '${note.isEmpty ? '' : ', $note'}',
        excludeSemantics: true,
        child: SizedBox(
          height: 40,
          child: Row(
            mainAxisAlignment: left
                ? MainAxisAlignment.end
                : MainAxisAlignment.start,
            children: left
                ? [
                    Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [label, if (note.isNotEmpty) side],
                      ),
                    ),
                    const SizedBox(width: OmniSpace.sm),
                    dot,
                  ]
                : [
                    dot,
                    const SizedBox(width: OmniSpace.sm),
                    Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [label, if (note.isNotEmpty) side],
                      ),
                    ),
                  ],
          ),
        ),
      );
    }

    return DetailPage(
      title: map.name,
      children: (context) => [
        Text(
          'Seen from above, USB at the ${map.usbAtTop ? 'top' : 'bottom'}. '
          'Its GPIOs work at ${map.is3v3 ? '3.3 V: 5 V on one can harm it' : '5 V'}.',
          style: OmniText.captionOf(context),
        ),
        const SizedBox(height: OmniSpace.md),
        Container(
          key: ValueKey('pinout-board-${map.id}'),
          decoration: OmniDepth.surface(
            color: palette.card,
            radius: BorderRadius.circular(OmniRadii.card),
          ),
          padding: const EdgeInsets.all(OmniSpace.md),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  children: [for (final p in map.left) pin(p, left: true)],
                ),
              ),
              Container(
                width: 28,
                margin: const EdgeInsets.symmetric(horizontal: OmniSpace.sm),
                height: 40.0 * map.left.length.clamp(map.right.length, 99),
                decoration: BoxDecoration(
                  color: palette.raised,
                  borderRadius: BorderRadius.circular(OmniRadii.iconBox),
                ),
              ),
              Expanded(
                child: Column(
                  children: [for (final p in map.right) pin(p, left: false)],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: OmniSpace.md),
        Text(
          'Good first pins: ${map.digital.take(6).map(map.gpioLabel).join(', ')}. '
          'For a reading: ${map.analog.take(4).map(map.gpioLabel).join(', ')}.',
          style: OmniText.body,
        ),
        const SizedBox(height: OmniSpace.sm),
        Text(
          'Checked against ${map.source}.',
          style: OmniText.captionOf(context),
        ),
      ],
    );
  }
}
