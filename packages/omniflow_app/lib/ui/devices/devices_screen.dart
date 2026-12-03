import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../api/engine_calls.dart';
import '../../state/clock.dart';
import '../../state/providers.dart';
import '../add/add_page.dart';
import '../design/design.dart';
import '../home/home_data.dart';
import '../help/screen_help.dart';
import '../home/house_switcher.dart';
import '../shell/shell.dart';
import '../tags/tags_page.dart' show TagsPage;
import 'device_text.dart';
import 'open_device.dart';

enum DevicesView { byRoom, byType, problems }

/// Which way Devices groups its list. Home's problem chip opens it on
/// Problems.
class DevicesViewNotifier extends Notifier<DevicesView> {
  @override
  DevicesView build() => DevicesView.byRoom;

  void show(DevicesView view) => state = view;
}

final devicesViewProvider = NotifierProvider<DevicesViewNotifier, DevicesView>(
  DevicesViewNotifier.new,
);

/// Whether a device needs the user: offline (the muted dot every screen
/// uses for offline), or waiting to be paired.
StatusKind? statusOf(DeviceView d) {
  if (!d.online) return StatusKind.offline;
  if (d.json['paired'] == false) return StatusKind.warning;
  if (d.json.containsKey('online')) return StatusKind.online;
  return null;
}

bool hasProblem(DeviceView d) {
  final s = statusOf(d);
  return s == StatusKind.offline || s == StatusKind.warning;
}

/// The things Devices lists: everything except people and places, which
/// live in Settings, Places and people.
List<DeviceView> listedDevices(List<Json> devices) => [
  for (final j in devices)
    if (!presenceDrivers.contains(j['driver'])) DeviceView(j),
];

/// The groups of By type, in the order they show.
const typeGroups = [
  'Lights',
  'Plugs',
  'TVs',
  'Sensors',
  'Boards',
  'Computers',
  'Phones',
  nfcTagsGroup,
  'Other',
];

/// The By type group of NFC tags, which opens the tags page.
const nfcTagsGroup = 'NFC tags';

/// The type group a device is listed under in By type, in plain words.
String typeGroup(DeviceView d, Map<String, Json> drivers) {
  switch (kindOf(d)) {
    case DeviceKind.tv:
      return 'TVs';
    case DeviceKind.board:
      return 'Boards';
    case DeviceKind.sensor:
      return 'Sensors';
    case DeviceKind.phone:
      return 'Phones';
    case DeviceKind.tag:
      return nfcTagsGroup;
    case DeviceKind.person || DeviceKind.place:
      return 'Other';
    case DeviceKind.simple:
      return switch (drivers[d.driver]?['category']) {
        'lighting' => 'Lights',
        'power' => 'Plugs',
        'computer' => 'Computers',
        'media' => 'TVs',
        'sensor' => 'Sensors',
        _ =>
          d.capabilityOf('level') != null ||
                  d.capabilityOf('color_temp') != null
              ? 'Lights'
              : d.hasPower
              ? 'Plugs'
              : 'Other',
      };
  }
}

/// Whether [d] matches what was typed in Devices' search: its name, room
/// or driver, ignoring case.
bool matchesQuery(DeviceView d, String query, Map<String, Json> drivers) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return true;
  return [
    d.name,
    d.room ?? '',
    shortDriverName(drivers[d.driver], d.driver),
  ].any((s) => s.toLowerCase().contains(q));
}

/// The user's order first, then by name.
int byOrderThenName(DeviceView a, DeviceView b) {
  const last = 1 << 20;
  final order = (a.order ?? last).compareTo(b.order ?? last);
  return order != 0
      ? order
      : a.name.toLowerCase().compareTo(b.name.toLowerCase());
}

/// The heading of the devices in no room, on Home and on Devices.
const notInARoom = 'Not in a room';

/// [devices] by room, the same way on Home and on Devices: by the room's
/// id (its name when the row has no id), rooms in their order, a room the
/// list does not know yet after them, and the devices in no room last.
/// Rooms with none of [devices] are left out.
List<({String title, List<DeviceView> devices})> roomGroups(
  List<DeviceView> devices,
  List<Room> rooms,
) {
  final byRoom = <String?, List<DeviceView>>{};
  for (final d in devices) {
    byRoom.putIfAbsent(d.roomId ?? d.room, () => []).add(d);
  }
  final out = <({String title, List<DeviceView> devices})>[];
  for (final r in rooms) {
    final ds = byRoom.remove(r.id) ?? byRoom.remove(r.name);
    if (ds != null) {
      out.add((title: r.name, devices: ds..sort(byOrderThenName)));
    }
  }
  final none = byRoom.remove(null);
  for (final e in byRoom.entries) {
    out.add((
      title: e.value.first.room ?? e.key!,
      devices: e.value..sort(byOrderThenName),
    ));
  }
  if (none != null) {
    out.add((title: notInARoom, devices: none..sort(byOrderThenName)));
  }
  return out;
}

/// Devices grouped into named sections, rooms in their order.
List<({String title, List<DeviceView> devices})> groupDevices(
  List<DeviceView> devices,
  DevicesView view,
  List<Room> rooms,
  Map<String, Json> drivers,
) {
  final groups = <String, List<DeviceView>>{};
  switch (view) {
    case DevicesView.byRoom:
      return roomGroups(devices, rooms);
    case DevicesView.byType:
      for (final g in typeGroups) {
        groups[g] = [];
      }
      for (final d in devices) {
        groups[typeGroup(d, drivers)]!.add(d);
      }
    case DevicesView.problems:
      final problems = devices.where(hasProblem).toList();
      if (problems.isNotEmpty) groups['Needs a look'] = problems;
  }
  return [
    for (final e in groups.entries)
      if (e.value.isNotEmpty)
        (title: e.key, devices: e.value..sort(byOrderThenName)),
  ];
}

/// Below this height (logical pixels) Devices scrolls its filters.
const shortScreen = 520.0;

/// 3.1: every thing, by room, by type or only the ones with a problem,
/// with a search field over the list. A row opens its page; on a wide
/// screen the page shows beside the list instead.
class DevicesScreen extends ConsumerStatefulWidget {
  const DevicesScreen({super.key});

  @override
  ConsumerState<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends ConsumerState<DevicesScreen> {
  final _search = TextEditingController();
  String? _selected;

  @override
  void initState() {
    super.initState();
    _search.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final view = ref.watch(devicesViewProvider);
    final devices = ref.watch(devicesProvider);
    final drivers = ref.watch(driversProvider).value ?? const {};
    final rooms = ref.watch(roomsProvider).value ?? const [];
    final listed = devices.value == null ? null : listedDevices(devices.value!);
    final problems = listed?.where(hasProblem).length ?? 0;
    final twoPanes = OmniWidth.of(context) == OmniWidth.expanded;
    final query = _search.text;
    // Beside a detail pane, or on a screen too short to keep them pinned
    // (a phone on its side), the view and the search scroll with the list.
    final inlineFilters =
        twoPanes || MediaQuery.sizeOf(context).height < shortScreen;
    final filters = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OmniSegmented<DevicesView>(
          key: const ValueKey('devices-view'),
          segments: [
            const OmniSegment(DevicesView.byRoom, 'By room'),
            const OmniSegment(DevicesView.byType, 'By type'),
            OmniSegment(
              DevicesView.problems,
              'Needs a look',
              count: problems == 0 ? null : problems,
            ),
          ],
          selected: view,
          onChanged: ref.read(devicesViewProvider.notifier).show,
        ),
        if (listed != null && listed.isNotEmpty)
          _SearchField(controller: _search),
      ],
    );
    Widget list(EdgeInsets padding) => _DeviceList(
      header: inlineFilters ? filters : null,
      devices: [
        for (final d in listed!)
          if (matchesQuery(d, query, drivers)) d,
      ],
      query: query,
      view: view,
      rooms: rooms,
      drivers: drivers,
      padding: padding,
      selected: twoPanes ? _selected : null,
      onOpen: twoPanes ? (id) => setState(() => _selected = id) : null,
    );
    // One search: the field over the list. Search and commands is on
    // Home.
    return TabPage.custom(
      title: 'Devices',
      actions: [
        const ScreenHelpButton(HelpScreen.devices),
        // Add is the + here, as on Home, so nothing floats over the list.
        if (listed?.isNotEmpty ?? false)
          OmniIconAction(
            key: const ValueKey('devices-add'),
            icon: OmniIcons.add,
            label: 'Add a device',
            onPressed: () => openAddThing(context),
          ),
      ],
      house: const HouseSwitcher(),
      filters: inlineFilters ? null : filters,
      state: OmniLoad.of(
        devices,
        isEmpty: (_) => listed?.isEmpty ?? false,
        error: engineSilent,
        onRetry: () => ref.invalidate(devicesProvider),
      ),
      empty: OmniEmptyState(
        icon: OmniIcons.devices,
        title: 'No devices yet',
        message: 'Add a light, a plug, a TV or a board to see it here.',
        action: OmniButton(
          key: const ValueKey('devices-add-empty'),
          label: 'Add something',
          icon: OmniIcons.add,
          expand: false,
          onPressed: () => openAddThing(context),
        ),
      ),
      body: (context, padding) => !twoPanes
          ? list(padding)
          : Padding(
              padding: EdgeInsets.only(
                left: padding.left,
                right: padding.right,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: 360,
                    child: list(padding.copyWith(left: 0, right: 0)),
                  ),
                  const SizedBox(width: OmniSpace.lg),
                  Expanded(
                    child: _DetailPane(
                      key: ValueKey('devices-detail-$_selected'),
                      id: _selected,
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

/// Filters the list as you type.
class _SearchField extends StatelessWidget {
  const _SearchField({required this.controller});

  final TextEditingController controller;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: OmniSpace.sm),
    child: TextField(
      key: const ValueKey('devices-filter'),
      controller: controller,
      textInputAction: TextInputAction.search,
      onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
      decoration: InputDecoration(
        hintText: 'Find a device',
        prefixIcon: Icon(
          OmniIcons.search,
          color: OmniPalette.of(context).muted,
        ),
        isDense: true,
        suffixIcon: controller.text.isEmpty
            ? null
            : OmniIconAction(
                key: const ValueKey('devices-filter-clear'),
                icon: OmniIcons.close,
                label: 'Clear search',
                onPressed: controller.clear,
              ),
      ),
    ),
  );
}

/// The right pane of a wide Devices: the chosen device's page, with its
/// own back stack, or a prompt to choose one.
class _DetailPane extends StatelessWidget {
  const _DetailPane({super.key, required this.id});

  final String? id;

  @override
  Widget build(BuildContext context) {
    final palette = OmniPalette.of(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(OmniRadii.card),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: palette.background,
          border: Border.all(color: palette.line),
          borderRadius: BorderRadius.circular(OmniRadii.card),
        ),
        child: id == null
            ? const OmniEmptyState(
                icon: OmniIcons.devices,
                title: 'Choose a device',
                message: 'Its controls and history show here.',
              )
            : Navigator(
                onGenerateRoute: (settings) => MaterialPageRoute<void>(
                  settings: RouteSettings(name: DeviceLink(id!).location),
                  builder: (_) => DeviceRoute(id: id!),
                ),
              ),
      ),
    );
  }
}

class _DeviceList extends ConsumerWidget {
  const _DeviceList({
    this.header,
    required this.devices,
    required this.query,
    required this.view,
    required this.rooms,
    required this.drivers,
    required this.padding,
    this.selected,
    this.onOpen,
  });

  /// The view and the search, when they scroll with the list.
  final Widget? header;
  final List<DeviceView> devices;
  final String query;

  /// The template's body padding, FAB clearance included.
  final EdgeInsets padding;
  final DevicesView view;
  final List<Room> rooms;
  final Map<String, Json> drivers;
  final String? selected;

  /// Shows a device beside the list. Null pushes its page.
  final void Function(String id)? onOpen;

  Widget _row(BuildContext context, WidgetRef ref, DeviceView d) => OmniListRow(
    key: ValueKey('device-row-${d.id}'),
    icon: iconOf(d, drivers),
    title: d.name,
    subtitle: rowSubtitle(
      d,
      shortDriverName(drivers[d.driver], d.driver),
      hour12: ref.watch(hour12Provider),
    ),
    dot: statusOf(d),
    selected: selected == d.id,
    onTap: () {
      // Unfocused first, so coming back does not bring the
      // keyboard up for the search field again.
      FocusManager.instance.primaryFocus?.unfocus();
      onOpen == null ? openDevice(context, d.id) : onOpen!(d.id);
    },
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // By room lists every device in its room, so its rooms are Home's
    // rooms, a room whose devices are all not answering too. By type lists
    // what answers, and the ones that do not are grouped at the end,
    // folded away when there is more than one.
    final keepAll = view != DevicesView.byType;
    final offline = keepAll
        ? const <DeviceView>[]
        : (devices.where((d) => !d.online).toList()..sort(byOrderThenName));
    final groups = groupDevices(
      keepAll
          ? devices
          : [
              for (final d in devices)
                if (d.online) d,
            ],
      view,
      rooms,
      drivers,
    );
    return RefreshIndicator(
      onRefresh: () => ref.read(devicesProvider.notifier).refresh(),
      child: ListView(
        key: const ValueKey('devices-list'),
        padding: padding,
        children: [
          ?header,
          if (groups.isEmpty && offline.isEmpty)
            query.trim().isNotEmpty
                ? OmniEmptyState(
                    icon: AreaIcons.notFound,
                    title: 'No device matches "${query.trim()}"',
                    message: 'Try part of its name, its room or its make.',
                    compact: true,
                  )
                : const OmniEmptyState(
                    icon: AreaIcons.ok,
                    title: 'Nothing needs a look',
                    message: 'Every device is answering.',
                    compact: true,
                  ),
          for (final g in groups) ...[
            if (g.title == nfcTagsGroup && view == DevicesView.byType)
              OmniSectionHeader(
                g.title,
                actionLabel: 'All tags',
                onAction: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const TagsPage()),
                ),
              )
            else
              OmniSectionHeader(g.title, trailingText: '${g.devices.length}'),
            for (final d in g.devices) _row(context, ref, d),
          ],
          if (offline.length == 1) ...[
            const OmniSectionHeader('Not answering', trailingText: '1'),
            _row(context, ref, offline.single),
          ] else if (offline.length > 1) ...[
            const SizedBox(height: OmniSpace.md),
            OmniDisclosure(
              key: const ValueKey('devices-not-answering'),
              icon: AreaIcons.offline,
              title: 'Not answering',
              summary: '${offline.length} devices',
              children: [for (final d in offline) _row(context, ref, d)],
            ),
          ],
        ],
      ),
    );
  }
}

/// What Devices and Home say when the engine did not answer the device
/// list, under the template's Try again.
const engineSilent =
    'OmniFlow is not answering. The part of the app that talks to your '
    'devices stopped. Try again, or restart the app if it keeps happening.';
