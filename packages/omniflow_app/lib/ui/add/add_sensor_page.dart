import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../api/engine_calls.dart';
import '../../state/providers.dart';
import '../boards/add_pin_page.dart';
import '../boards/pin_parts.dart' show PinPart;
import '../design/design.dart';
import '../make/make_screen.dart' show boardsIn, boardLine, plugInBoard;
import 'add_by_hand_page.dart';

/// Add, Sensors: first the sensor or button wired to one of your boards,
/// which opens that board's Add a sensor or button, then the readings that
/// come from Home Assistant or an MQTT broker.
class AddSensorPage extends ConsumerWidget {
  const AddSensorPage({super.key, this.part});

  /// The part already chosen (from search), so the board's flow starts at
  /// its wiring.
  final PinPart? part;

  /// The board to add a part to: the only one, or the one picked. Null
  /// when there is none or the sheet was closed.
  static Future<String?> _board(
    BuildContext context,
    List<DeviceView> boards,
  ) async {
    if (boards.length == 1) return boards.single.id;
    return showPickerSheet<String>(
      context,
      title: 'Which board is it on?',
      sections: [
        PickerSection([
          for (final b in boards)
            PickerItem(
              key: ValueKey('add-sensor-on-${b.id}'),
              value: b.id,
              title: b.name,
              subtitle: boardLine(b),
              icon: OmniIcons.board,
            ),
        ]),
      ],
    );
  }

  Future<void> _onBoard(
    BuildContext context,
    WidgetRef ref,
    List<DeviceView> boards,
  ) async {
    if (boards.isEmpty) {
      await plugInBoard(context, ref);
      return;
    }
    final id = await _board(context, boards);
    if (id == null || !context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AddPinPage(id: id, part: part),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final boards = boardsIn(ref.watch(devicesProvider).value ?? const []);
    return ListPage(
      title: part == null
          ? 'Add a sensor'
          : 'Add a ${part!.label.toLowerCase()}',
      children: (context) => [
        const OmniSectionHeader('On your board'),
        OmniListRow(
          key: const ValueKey('add-sensor-board'),
          icon: OmniIcons.board,
          title: 'A sensor or button on your board',
          subtitle: boards.isEmpty
              ? 'Motion, a door, a button or a reading. Plug in a board first'
              : 'Motion, a door, a button or a reading, wired to a pin',
          subtitleLines: 2,
          chevron: true,
          onTap: () => _onBoard(context, ref, boards),
        ),
        const OmniSectionHeader('From another system'),
        OmniListRow(
          key: const ValueKey('add-sensor-other'),
          icon: OmniIcons.sensor,
          title: 'Home Assistant or MQTT',
          subtitle: 'A reading another system already has',
          chevron: true,
          divider: false,
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const AddByHandPage(kind: 'sensors'),
            ),
          ),
        ),
      ],
    );
  }
}
