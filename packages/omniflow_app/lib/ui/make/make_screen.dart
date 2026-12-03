import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../api/engine_calls.dart';
import '../../state/device_features.dart';
import '../../state/providers.dart';
import '../../tools/samples/sample_index.dart';
import '../add/add_by_hand_page.dart';
import '../boards/board_maps.dart';
import '../boards/board_pins.dart';
import '../boards/firmware_sheet.dart';
import '../boards/usb_board.dart';
import '../design/design.dart';
import '../devices/device_text.dart';
import '../devices/open_device.dart';
import '../help/screen_help.dart';
import '../home/home_data.dart' show driversProvider;
import '../settings/settings_screen.dart' show SettingsGroup;
import '../shell/links.dart';
import '../tools/ble_scanner_page.dart';
import '../tools/calc/calculators_page.dart';
import '../tools/network/network_providers.dart';
import '../tools/network/network_scanner_page.dart';
import '../tools/network/ping_page.dart';
import '../tools/network/speed_test_page.dart';
import '../tools/network/wake_page.dart';
import '../tools/network/wifi_channels_page.dart';
import '../tools/samples_page.dart';
import '../tools/serial_ports_page.dart';
import '../tools/tool_providers.dart';
import '../tools/tools_page.dart' show PinoutPage, PinoutsPage, pinoutBoards;

/// The board last opened, so Make can offer to carry on with it. Kept for
/// the life of the app; on a fresh start Make offers the first board.
class LastBoardNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String id) => state = id;
}

final lastBoardProvider = NotifierProvider<LastBoardNotifier, String?>(
  LastBoardNotifier.new,
);

/// The boards among [devices], in the user's order.
List<DeviceView> boardsIn(List<Json> devices) => [
  for (final j in devices)
    if (kindOf(DeviceView(j)) == DeviceKind.board) DeviceView(j),
];

/// What a board row says: whether it runs OmniFlow, then its parts.
String boardLine(DeviceView d) {
  final parts = NamedPin.ofDevice(d.json).map((p) => p.label).toList();
  return [
    if (d.json['asleep'] == true)
      'Asleep'
    else if (d.online)
      'Running OmniFlow'
    else
      'Not answering',
    switch (parts.length) {
      0 => 'no parts yet',
      <= 3 => parts.join(', '),
      _ => '${parts.take(2).join(', ')} and ${parts.length - 2} more',
    },
  ].join(' · ');
}

/// Make's +: on a phone that takes a USB board, plug one in and set it
/// up; anywhere else, add one that is already on the Wi-Fi.
Future<void> plugInBoard(BuildContext context, WidgetRef ref) =>
    ref.read(deviceFeaturesProvider).usbBoards
    ? showUsbBoardSheet(context)
    : Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => const AddByHandPage(kind: 'boards'),
        ),
      );

/// Make: everything for the boards you build. In front: carry on with the
/// last board, your boards, learning, talking to a board and the programs
/// to put on one. Collapsed: the calculators and pinouts, and the network
/// tools. Its + plugs in a board.
class MakeScreen extends ConsumerWidget {
  const MakeScreen({super.key});

  static void _push(BuildContext context, Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final devices = ref.watch(devicesProvider);
    final boards = boardsIn(devices.value ?? const [])
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final lastId = ref.watch(lastBoardProvider);
    final last =
        boards.where((b) => b.id == lastId).firstOrNull ?? boards.firstOrNull;
    final route = ref.watch(flashRouteProvider);
    final system = ref.watch(netSystemProvider);
    final samples = ref.watch(samplesProvider).value?.length;
    final drivers = ref.watch(driversProvider).value ?? const {};
    return TabPage(
      title: 'Make',
      fab: false,
      actions: [
        const ScreenHelpButton(HelpScreen.make),
        OmniIconAction(
          key: const ValueKey('make-plug-in'),
          icon: OmniIcons.add,
          label: 'Plug in a board',
          onPressed: () => plugInBoard(context, ref),
        ),
      ],
      children: (context) => [
        // With one board, Your boards already is the way back to it.
        if (last != null && boards.length > 1) ...[
          const OmniSectionHeader('Continue'),
          OmniCard(
            key: const ValueKey('make-continue'),
            padding: const EdgeInsets.symmetric(
              horizontal: OmniSpace.md,
              vertical: OmniSpace.xs,
            ),
            child: OmniListRow(
              icon: OmniIcons.board,
              title: last.name,
              subtitle: boardLine(last),
              subtitleLines: 2,
              dot: last.online ? StatusKind.online : StatusKind.offline,
              chevron: true,
              divider: false,
              onTap: () => openDevice(context, last.id),
            ),
          ),
        ],
        OmniSectionHeader(
          'Your boards',
          trailingText: boards.isEmpty ? null : '${boards.length}',
        ),
        if (boards.isEmpty)
          OmniEmptyState(
            key: const ValueKey('make-no-boards'),
            icon: OmniIcons.board,
            title: 'No boards yet',
            message:
                'Plug in an ESP32, a Pico W or an Uno, and wire a button, a '
                'relay or a sensor to it.',
            padding: const EdgeInsets.symmetric(vertical: OmniSpace.lg),
            action: OmniButton.ghost(
              key: const ValueKey('make-plug-in-empty'),
              label: 'Plug in a board',
              icon: OmniIcons.add,
              expand: false,
              onPressed: () => plugInBoard(context, ref),
            ),
          )
        else
          SettingsGroup(
            children: [
              for (final (i, b) in boards.indexed)
                OmniListRow(
                  key: ValueKey('make-board-${b.id}'),
                  icon: iconOf(b, drivers),
                  title: b.name,
                  subtitle: boardLine(b),
                  subtitleLines: 2,
                  dot: b.online ? null : StatusKind.offline,
                  chevron: true,
                  divider: i < boards.length - 1,
                  onTap: () => openDevice(context, b.id),
                ),
            ],
          ),
        const OmniSectionHeader('Learn electronics'),
        SettingsGroup(
          children: [
            OmniListRow(
              key: const ValueKey('make-learn'),
              icon: Symbols.school_rounded,
              title: 'Lessons are coming',
              subtitle: 'Until then, each sample program shows its wiring',
              subtitleLines: 2,
              chevron: true,
              divider: false,
              onTap: () => _push(context, const LearnPage()),
            ),
          ],
        ),
        const OmniSectionHeader('Talk to a board'),
        SettingsGroup(
          children: [
            OmniListRow(
              key: const ValueKey('tools-terminal'),
              icon: OmniIcons.terminal,
              title: 'Serial terminal',
              subtitle: route == FlashRoute.none
                  ? 'Not on an iPhone: it has no serial port for apps'
                  : 'See what a board on USB or Bluetooth prints',
              subtitleLines: 2,
              chevron: route != FlashRoute.none,
              onTap: route == FlashRoute.none
                  ? null
                  : () => _push(context, const SerialPortsPage()),
            ),
            OmniListRow(
              key: const ValueKey('tools-ble'),
              icon: OmniIcons.bluetooth,
              title: 'Bluetooth scanner',
              subtitle: 'Devices, beacons and BLE boards in reach',
              chevron: true,
              divider: false,
              onTap: () => _push(context, const BleScannerPage()),
            ),
          ],
        ),
        const OmniSectionHeader('Programs'),
        SettingsGroup(
          children: [
            OmniListRow(
              key: const ValueKey('tools-samples'),
              icon: Symbols.code_rounded,
              title: 'Sample programs',
              subtitle: samples == null
                  ? 'Programs to try, with parts and wiring'
                  : '$samples to try, with parts and wiring',
              chevron: true,
              onTap: () => _push(context, const SamplesPage()),
            ),
            OmniListRow(
              key: const ValueKey('tools-firmware'),
              icon: OmniIcons.board,
              title: 'Put OmniFlow on a board',
              subtitle: route == FlashRoute.none
                  ? 'Needs Android or a computer, with a USB cable'
                  : 'Or install your own program file',
              chevron: route != FlashRoute.none,
              divider: false,
              onTap: route == FlashRoute.none
                  ? null
                  : () => showFirmwareSheet(context),
            ),
          ],
        ),
        const SizedBox(height: OmniSpace.md),
        OmniDisclosure(
          key: const ValueKey('make-look-up'),
          icon: Symbols.menu_book_rounded,
          title: 'Look things up',
          summary: 'Calculators, and the pins of ${pinoutBoards.length} boards',
          children: [
            OmniListRow(
              key: const ValueKey('tools-calc'),
              icon: Symbols.calculate_rounded,
              title: 'Calculators',
              subtitle: 'Resistors, LEDs, dividers, batteries',
              chevron: true,
              onTap: () => _push(context, const CalculatorsPage()),
            ),
            OmniListRow(
              key: const ValueKey('tools-pinouts'),
              icon: Symbols.memory_rounded,
              title: 'Board pinouts',
              subtitle: 'Every pin of ${pinoutBoards.length} boards',
              chevron: true,
              divider: false,
              onTap: () => _push(context, const PinoutsPage()),
            ),
          ],
        ),
        OmniDisclosure(
          key: const ValueKey('make-network'),
          icon: NetIcons.scanner,
          title: 'Network tools',
          summary: 'What is on your Wi-Fi, and how fast it is',
          children: [
            OmniListRow(
              key: const ValueKey('tools-net-scan'),
              icon: NetIcons.scanner,
              title: 'Network scanner',
              subtitle: 'Every device on your Wi-Fi',
              chevron: true,
              onTap: () => _push(context, const NetworkScannerPage()),
            ),
            OmniListRow(
              key: const ValueKey('tools-net-ping'),
              icon: NetIcons.ping,
              title: 'Ping and port check',
              subtitle: 'Does a device answer, and on which ports',
              chevron: true,
              onTap: () => _push(context, const PingPage()),
            ),
            OmniListRow(
              key: const ValueKey('tools-net-wake'),
              icon: NetIcons.wake,
              title: 'Wake and watch',
              subtitle: 'Wake a computer, or watch a device',
              chevron: true,
              onTap: () => _push(context, const WakePage()),
            ),
            OmniListRow(
              key: const ValueKey('tools-net-speed'),
              icon: NetIcons.speed,
              title: 'Speed test',
              subtitle: 'Your internet speed, with its history',
              chevron: true,
              onTap: () => _push(context, const SpeedTestPage()),
            ),
            OmniListRow(
              key: const ValueKey('tools-net-wifi'),
              icon: NetIcons.channels,
              title: 'Wi-Fi channels',
              subtitle: system == NetSystem.ios
                  ? 'Not on an iPhone: iOS does not allow it'
                  : 'The quietest channel for your Wi-Fi',
              chevron: true,
              divider: false,
              onTap: () => _push(context, const WifiChannelsPage()),
            ),
          ],
        ),
      ],
    );
  }
}

/// Learn electronics, until the lessons land: what is coming, and the
/// sample programs to start with now.
class LearnPage extends StatelessWidget {
  const LearnPage({super.key});

  @override
  Widget build(BuildContext context) => ListPage(
    title: 'Learn electronics',
    children: (context) => [
      OmniEmptyState(
        key: const ValueKey('learn-coming'),
        icon: Symbols.school_rounded,
        title: 'Lessons are coming',
        message:
            'Short lessons from a first blinking LED to a sensor in your '
            'home, each with its wiring and a check that it works. Until '
            'then, every sample program shows its parts and how to wire it.',
        action: OmniButton(
          key: const ValueKey('learn-samples'),
          label: 'Open the sample programs',
          icon: Symbols.code_rounded,
          expand: false,
          onPressed: () => Navigator.of(
            context,
          ).push(MaterialPageRoute<void>(builder: (_) => const SamplesPage())),
        ),
      ),
    ],
  );
}

/// One sample's page from its link: the sample once the list has loaded.
class SampleRoute extends ConsumerWidget {
  const SampleRoute({super.key, required this.id});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final samples = ref.watch(samplesProvider);
    final sample = samples.value?.where((s) => s.id == id).firstOrNull;
    if (sample != null) return SamplePage(sample: sample);
    return DetailPage(
      title: 'Sample program',
      state: OmniLoad.of<List<Sample>>(
        samples,
        isEmpty: (_) => true,
        error: 'The samples did not load.',
      ),
      notFound: const OmniEmptyState(
        icon: AreaIcons.notFound,
        title: 'There is no such sample',
        message: 'It may have been renamed. Find it under Sample programs.',
      ),
      children: (_) => const [],
    );
  }
}

/// One board's pinout from its link, or the list of pinouts for a board
/// this app has no drawing of.
Widget pinoutRoute(String board) {
  final map =
      pinoutBoards.where((m) => m.id == board).firstOrNull ??
      boardMapFor(board);
  return map == null ? const PinoutsPage() : PinoutPage(map: map);
}

/// The way each [ScreenLink] in Make reaches its page.
Widget? makePageFor(AppScreen screen) => switch (screen) {
  AppScreen.terminal => const SerialPortsPage(),
  AppScreen.bluetooth => const BleScannerPage(),
  AppScreen.samples => const SamplesPage(),
  AppScreen.learn => const LearnPage(),
  AppScreen.calculators => const CalculatorsPage(),
  AppScreen.pinouts => const PinoutsPage(),
  AppScreen.networkScanner => const NetworkScannerPage(),
  AppScreen.ping => const PingPage(),
  AppScreen.wake => const WakePage(),
  AppScreen.speedTest => const SpeedTestPage(),
  AppScreen.wifiChannels => const WifiChannelsPage(),
  _ => null,
};
