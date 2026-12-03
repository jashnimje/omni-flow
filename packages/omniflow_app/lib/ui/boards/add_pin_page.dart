import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../api/engine_calls.dart';
import '../../api/plain_error.dart';
import '../../state/providers.dart';
import '../design/design.dart';
import 'board_maps.dart';
import 'board_page.dart' show saveBoardPins;
import 'board_pins.dart';
import 'part_automations.dart';
import 'pin_parts.dart';
import 'wiring_picture.dart';

import 'package:material_symbols_icons/symbols.dart';

import '../tools/samples_page.dart' show SamplesPage;
import '../tools/tools_page.dart' show PinoutPage, PinoutsPage;

/// 5.2 Add a sensor or button, as four steps: what is being connected (a motion
/// sensor, a button, a door sensor, a relay and more, or Other for the
/// generic form), how to wire it with a free, safe pin already picked, a
/// live test with the pin set on the board, and the ready-made automations
/// for the part. Pops the save's [PinsSaved] once the pin is kept.
class AddPinPage extends ConsumerStatefulWidget {
  const AddPinPage({super.key, required this.id, this.part});

  /// The board device.
  final String id;

  /// The part to start from, skipping the picker.
  final PinPart? part;

  /// How long the test waits for a first change before it says what to
  /// check.
  static const quietAfter = Duration(seconds: 60);

  @override
  ConsumerState<AddPinPage> createState() => _AddPinPageState();
}

class _AddPinPageState extends ConsumerState<AddPinPage> {
  static const _steps = 4;

  final _name = TextEditingController();
  final _typed = TextEditingController();
  late PinPart? _part = widget.part;
  late var _step = widget.part == null ? 1 : 2;
  Reply<BoardInfo>? _info;
  int? _picked;
  var _choosePin = false;
  var _activeLow = false;
  var _saving = false;
  ApiFailure? _refused;

  /// The pins before the test step set this one on the board, to put back
  /// when the user goes back or leaves without saving.
  Json? _before;
  PinsSaved? _saved;
  late final EngineApi _api = EngineApi(ref.read(engineClientProvider));

  // The test step.
  var _changes = 0;
  var _quiet = false;
  Timer? _quietTimer;
  double _servo = 90;
  final _added = <PartOffer>{};

  @override
  void initState() {
    super.initState();
    if (widget.part case final part?) _nameFor(part);
    unawaited(_describe());
  }

  @override
  void dispose() {
    _quietTimer?.cancel();
    if (_before case final before?) {
      unawaited(_api.saveBoardPins(widget.id, before));
    }
    _name.dispose();
    _typed.dispose();
    super.dispose();
  }

  Future<void> _describe() async {
    final reply = await _api.boardDescribe(widget.id);
    if (mounted) setState(() => _info = reply);
  }

  Json? get _device => ref
      .watch(devicesProvider)
      .value
      ?.where((d) => d['id'] == widget.id)
      .firstOrNull;

  List<BoardGpio> get _gpios => _info?.value?.gpios ?? const [];

  BoardMap? get _map => boardMapFor(_info?.value?.board);

  String get _pinName => pinNameFor(_name.text);

  /// The part's own name, or "Motion 2" when the board has a Motion.
  void _nameFor(PinPart part) {
    final taken = {
      for (final p in NamedPin.ofDevice(_device ?? const {})) p.name,
    };
    var name = part.defaultName;
    for (var n = 2; taken.contains(pinNameFor(name)); n++) {
      name = '${part.defaultName} $n';
    }
    _name.text = name;
  }

  void _pick(PinPart part) => setState(() {
    _part = part;
    _picked = null;
    _choosePin = false;
    _activeLow = false;
    _refused = null;
    if (part != PinPart.other) {
      _nameFor(part);
      _step = 2;
    }
  });

  Map<int, String> _used(Json? device) => {
    if (device != null)
      for (final p in NamedPin.ofDevice(device))
        if (p.name != _pinName || _step < 3) p.pin: p.label,
  };

  int? _suggested(Json? device) => suggestPin(
    map: _map,
    part: _part!,
    gpios: _gpios,
    used: _used(device).keys.toSet(),
    boot: _info?.value?.bootPins ?? const {},
  );

  int? _pin(Json? device) => _info != null && _gpios.isEmpty && _map == null
      ? int.tryParse(_typed.text.trim())
      : _picked ?? _suggested(device);

  /// Sets the pin on the board for the test, keeping the pins before.
  Future<void> _test(Json device, int pin) async {
    final name = _pinName;
    final raw = NamedPin.rawOf(device);
    if (raw[name] is Map) {
      final old = NamedPin.ofDevice(device).firstWhere((p) => p.name == name);
      final ok = await confirm(
        context,
        title: 'Replace ${old.label}?',
        body:
            '${old.label} is ${old.description}. Going on makes it GPIO $pin '
            'and the old wiring stops working.',
        action: 'Replace',
        destructive: true,
      );
      if (!ok || !mounted) return;
    }
    final spec = NamedPin.forPart(
      _part!,
      name: name,
      pin: pin,
      invert: _activeLow,
    );
    setState(() {
      _saving = true;
      _refused = null;
    });
    final reply = await saveBoardPins(ref, widget.id, {
      ...raw,
      name: spec.toJson(),
    }, quiet: true);
    if (!mounted) return;
    setState(() {
      _saving = false;
      _refused = reply.failure;
      if (reply.value case final saved?) {
        _before = raw;
        _saved = saved;
        _step = 3;
        _changes = 0;
        _startQuiet();
      }
    });
  }

  void _startQuiet() {
    _quietTimer?.cancel();
    _quiet = false;
    if (!(_part?.isInput ?? false)) return;
    _quietTimer = Timer(AddPinPage.quietAfter, () {
      if (mounted && _changes == 0) setState(() => _quiet = true);
    });
  }

  /// Back from the test: the board goes back to the pins it had.
  Future<void> _untest() async {
    final before = _before;
    _quietTimer?.cancel();
    setState(() {
      _before = null;
      _step = 2;
    });
    if (before != null) {
      await saveBoardPins(ref, widget.id, before, quiet: true);
    }
  }

  void _keep() {
    _quietTimer?.cancel();
    setState(() {
      _before = null;
      _step = 4;
    });
  }

  void _back() {
    if (_part == PinPart.other && widget.part == null) {
      setState(() => _part = null);
      return;
    }
    switch (_step) {
      case 3:
        unawaited(_untest());
      case 4:
        Navigator.of(context).pop(_saved);
      case 2 when widget.part == null:
        setState(() {
          _step = 1;
          _part = null;
        });
      default:
        Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    // The live value: each change the board reports to the test step.
    ref.listen(devicesProvider, (previous, next) {
      if (_step != 3) return;
      Object? valueIn(AsyncValue<List<Json>>? devices) =>
          ((devices?.value?.where((d) => d['id'] == widget.id).firstOrNull ??
                  const {})['state']
              as Map?)?[_pinName];
      final before = valueIn(previous);
      final now = valueIn(next);
      if (before == null || now == null || before == now) return;
      setState(() {
        _changes++;
        _quiet = false;
      });
      _quietTimer?.cancel();
    });
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: switch ((_part, _step)) {
        (PinPart.other, _) => OtherPinForm(id: widget.id),
        (null, _) || (_, 1) => _picker(context),
        (final part?, 2) => _wire(context, part),
        (final part?, 3) => _tryIt(context, part),
        (final part?, _) => _done(context, part),
      },
    );
  }

  Widget _picker(BuildContext context) => StepFlow(
    key: const ValueKey('part-picker'),
    title: 'Add a sensor or button',
    count: _steps,
    current: 1,
    close: false,
    heading: 'What are you connecting?',
    why: 'OmniFlow sets the pin up for it and shows how to wire it.',
    onPrimary: null,
    missing: 'Tap what you are connecting.',
    children: (context) => [
      for (final p in PinPart.values)
        OmniListRow(
          key: ValueKey('part-${p.name}'),
          icon: p.icon,
          title: p.label,
          subtitle: p.detail,
          chevron: true,
          onTap: () => _pick(p),
        ),
    ],
  );

  Widget _wire(BuildContext context, PinPart part) {
    final device = _device;
    final info = _info?.value;
    final map = _map;
    final pin = _pin(device);
    final suggested = _suggested(device);
    final boot = pin != null && (info?.bootPins.contains(pin) ?? false);
    final noDescribe = _info != null && _gpios.isEmpty;
    final ready =
        device != null && _pinName.isNotEmpty && pin != null && !_saving;
    return StepFlow(
      key: const ValueKey('part-wire'),
      title: 'Add a sensor or button',
      count: _steps,
      current: 2,
      close: false,
      heading: 'Wire the ${part.label.toLowerCase()}',
      why: map == null
          ? 'Connect it with the board unplugged.'
          : 'Connect it to the ${map.name} with the board unplugged.',
      state: OmniLoad.flags(loading: _info == null),
      onBack: _back,
      primaryLabel: _saving ? 'Setting it up' : 'Next',
      primaryKey: const ValueKey('part-next'),
      onPrimary: ready ? () => _test(device, pin) : null,
      missing: _saving ? null : 'Give it a name and pick a pin first.',
      banners: [
        if (_refused case final failure?)
          OmniBanner.error(
            key: const ValueKey('part-refused'),
            failure.issues.isEmpty
                ? failure.message
                : [
                    for (final i in failure.issues)
                      plainError('invalid', i.message),
                  ].join(' '),
          ),
      ],
      children: (context) => [
        TextField(
          key: const ValueKey('part-name'),
          controller: _name,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(
            labelText: 'Name',
            helperText:
                _pinName.isEmpty || _pinName == _name.text.trim().toLowerCase()
                ? null
                : 'Saved as $_pinName',
          ),
          onChanged: (_) => setState(() => _refused = null),
        ),
        const SizedBox(height: OmniSpace.md),
        if (map != null && pin != null && map.pinForGpio(pin) != null)
          OmniCard(
            key: const ValueKey('part-wiring'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                WiringPicture(map: map, part: part, gpio: pin),
                const SizedBox(height: OmniSpace.md),
                for (final (i, line) in wiringLines(map, part, pin).indexed)
                  Padding(
                    padding: const EdgeInsets.only(bottom: OmniSpace.xs),
                    child: Text(
                      line,
                      key: ValueKey('wiring-line-$i'),
                      style: OmniText.body,
                    ),
                  ),
              ],
            ),
          )
        else if (pin != null && !noDescribe) ...[
          const OmniBanner.info(
            key: ValueKey('part-no-picture'),
            'There is no picture of this board yet. Wire it like this, using '
            'the names printed next to its pins.',
          ),
          for (final (i, line) in genericWiringLines(part, pin).indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: OmniSpace.xs),
              child: Text(
                line,
                key: ValueKey('wiring-line-$i'),
                style: OmniText.body,
              ),
            ),
        ],
        if (map != null)
          for (final note in voltageNotes(map, part))
            note.warn
                ? OmniBanner.warning(
                    note.text,
                    key: const ValueKey('part-volts-warning'),
                  )
                : Padding(
                    padding: const EdgeInsets.only(bottom: OmniSpace.sm),
                    child: Text(
                      note.text,
                      key: const ValueKey('part-volts-note'),
                      style: OmniText.captionOf(context),
                    ),
                  ),
        if (noDescribe && map == null) ...[
          const OmniBanner.warning(
            key: ValueKey('pin-no-describe'),
            'The board is not answering, so OmniFlow cannot list its pins. '
            'Type the GPIO number printed next to the pin.',
          ),
          TextField(
            key: const ValueKey('pin-number'),
            controller: _typed,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'GPIO number'),
            onChanged: (_) => setState(() => _refused = null),
          ),
        ] else ...[
          if (suggested == null && _picked == null && !noDescribe)
            const OmniBanner.warning(
              key: ValueKey('part-no-free-pin'),
              'No free pin can do this. Pick one below, or remove a pin you no '
              'longer use.',
            ),
          _GpioNote(map: map),
          if (pin != null)
            OmniListRow(
              key: const ValueKey('part-pin'),
              icon: OmniIcons.board,
              title: 'Signal pin',
              subtitle: pin == suggested
                  ? 'Free and safe to use'
                  : 'Picked by you',
              value: map?.gpioLabel(pin) ?? 'GPIO $pin',
              trailing: TextButton(
                key: const ValueKey('part-change-pin'),
                onPressed: () => setState(() => _choosePin = !_choosePin),
                child: Text(_choosePin ? 'Done' : 'Change'),
              ),
            ),
          if ((_choosePin || pin == null) && _gpios.isNotEmpty)
            PinGrid(
              gpios: _gpios,
              mode: part.mode,
              picked: pin,
              used: _used(device),
              boot: info?.bootPins ?? const {},
              onPick: (p) => setState(() {
                _picked = p;
                _refused = null;
              }),
            ),
        ],
        const SizedBox(height: OmniSpace.sm),
        if (boot)
          OmniBanner.warning(
            key: const ValueKey('pin-boot-warning'),
            'GPIO $pin is a boot pin on ${boardTypeLabel(info?.board)}: it '
            'can stop the board starting if it is held the wrong way at '
            'power on. Pick another pin if one is free.',
          ),
        if (part == PinPart.relay)
          OmniCard(
            title: 'Switches on when the pin is low',
            trailing: Semantics(
              label: 'Switches on when the pin is low',
              child: Switch(
                key: const ValueKey('part-active-low'),
                value: _activeLow,
                onChanged: (v) => setState(() => _activeLow = v),
              ),
            ),
            child: Text(
              'Many relay boards switch on when their IN pin is pulled low. '
              'Turn this on if yours clicks on when it should be off.',
              style: OmniText.captionOf(context),
            ),
          ),
      ],
    );
  }

  Widget _tryIt(BuildContext context, PinPart part) {
    final state = DeviceView(_device ?? const {}).state;
    final value = state[_pinName];
    final offline = _saved?.provisionError != null;
    return StepFlow(
      key: const ValueKey('part-test'),
      title: 'Add a sensor or button',
      count: _steps,
      current: 3,
      close: false,
      heading: 'Test it',
      why: part.isInput
          ? '${part.tryIt}. The reading below changes as the board sees it.'
          : '${part.tryIt}. Check it does what you expect.',
      onBack: _back,
      primaryLabel: 'Save',
      primaryKey: const ValueKey('part-save'),
      onPrimary: _keep,
      banners: [
        if (offline)
          const OmniBanner.warning(
            key: ValueKey('part-test-offline'),
            'The board is not answering, so it cannot be tested now. Save '
            'keeps the pin, and the board is set up when it answers.',
          ),
        for (final w in _saved?.warnings ?? const <String>[])
          OmniBanner.warning(w, key: ValueKey('pin-warning-$w')),
      ],
      children: (context) => [
        if (part.isInput) ...[
          Semantics(
            liveRegion: true,
            child: OmniHeroCard(
              key: const ValueKey('part-live'),
              icon: part.icon,
              centered: true,
              tone: value == true ? HeroTone.accent : HeroTone.plain,
              title: part.reading(value),
              subtitle: _changes == 0
                  ? part.tryIt
                  : 'It works: $_changes ${_changes == 1 ? 'change' : 'changes'} seen',
            ),
          ),
          if (_quiet)
            OmniBanner.info(part.quietHint, key: const ValueKey('part-quiet')),
        ] else if (part == PinPart.servo)
          OmniLabelledSlider(
            key: const ValueKey('part-try-servo'),
            label: 'Angle',
            value: _servo,
            max: 180,
            step: 10,
            format: (v) => '${v.round()}°',
            onChanged: (v) => setState(() => _servo = v),
            onChangeEnd: (v) => ref.read(engineApiProvider).invoke(
              widget.id,
              _pinName,
              {'value': v.round()},
            ),
          )
        else
          OmniCard(
            title: 'Turn it on',
            trailing: Semantics(
              label: 'Turn it on',
              child: Switch(
                key: const ValueKey('part-try-switch'),
                value: value == true,
                onChanged: (v) => ref.read(engineApiProvider).invoke(
                  widget.id,
                  _pinName,
                  {'value': v},
                ),
              ),
            ),
            child: Text(switch (part) {
              PinPart.relay => 'You hear it click as it switches.',
              PinPart.buzzer => 'It beeps while it is on.',
              _ => 'It lights while it is on.',
            }, style: OmniText.captionOf(context)),
          ),
      ],
    );
  }

  Widget _done(BuildContext context, PinPart part) {
    final offers = PartOffer.forPart(part);
    final pin = NamedPin.ofDevice(_device ?? const {})
        .where((p) => p.name == _pinName)
        .firstOrNull;
    return StepFlow(
      key: const ValueKey('part-done-step'),
      title: 'Add a sensor or button',
      count: _steps,
      current: 4,
      close: false,
      heading: '${pin?.label ?? _name.text.trim()} is ready',
      why: offers.isEmpty
          ? 'It shows on the board page and in automations.'
          : 'It shows on the board page and in automations. Start with one '
                'of these, or make your own later.',
      primaryLabel: 'Done',
      primaryKey: const ValueKey('part-done'),
      onPrimary: () => Navigator.of(context).pop(_saved),
      children: (context) => [
        if (sampleQueryFor(part) case final query?)
          OmniListRow(
            key: const ValueKey('part-samples'),
            icon: Symbols.code_rounded,
            title: 'Sample programs for a ${part.label.toLowerCase()}',
            subtitle: 'To try it on its own, with its wiring',
            chevron: true,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => SamplesPage(initialQuery: query),
              ),
            ),
          ),
        if (pin != null)
          for (final offer in offers)
            OmniListRow(
              key: ValueKey('offer-${offer.name}'),
              icon: offer.icon,
              title: offer.title,
              subtitle: _added.contains(offer) ? 'Added' : offer.subtitle,
              chevron: !_added.contains(offer),
              trailing: _added.contains(offer)
                  ? Icon(OmniIcons.check, color: OmniPalette.of(context).accent)
                  : null,
              onTap: () async {
                final added = await openPartOffer(
                  context,
                  boardId: widget.id,
                  pin: pin,
                  offer: offer,
                );
                if (added == true && mounted) {
                  setState(() => _added.add(offer));
                }
              },
            ),
      ],
    );
  }
}

/// The generic form of 5.2, the Other choice of the part picker: a name,
/// what is wired to it in plain words, the GPIO grid with only the pins
/// that can do that job enabled, used pins marked and boot pins warned,
/// then the role's options. Pops the save's [PinsSaved] when it worked.
class OtherPinForm extends ConsumerStatefulWidget {
  const OtherPinForm({super.key, required this.id});

  /// The board device.
  final String id;

  @override
  ConsumerState<OtherPinForm> createState() => _OtherPinFormState();
}

class _OtherPinFormState extends ConsumerState<OtherPinForm> {
  final _name = TextEditingController();
  final _typed = TextEditingController();
  var _role = PinRole.button;
  var _toGround = true;
  var _activeLow = false;
  int? _picked;
  Reply<BoardInfo>? _info;
  ApiFailure? _refused;
  var _saving = false;

  @override
  void initState() {
    super.initState();
    unawaited(_describe());
  }

  @override
  void dispose() {
    _name.dispose();
    _typed.dispose();
    super.dispose();
  }

  Future<void> _describe() async {
    final reply = await EngineApi(ref.read(engineClientProvider))
        .boardDescribe(widget.id);
    if (mounted) setState(() => _info = reply);
  }

  Json? get _device => ref
      .watch(devicesProvider)
      .value
      ?.where((d) => d['id'] == widget.id)
      .firstOrNull;

  String get _mode => _role.mode(toGround: _toGround);

  List<BoardGpio> get _gpios => _info?.value?.gpios ?? const [];

  bool _can(BoardGpio g, String mode) => g.caps.contains(capabilityFor(mode));

  bool _roleOffered(PinRole role) =>
      _gpios.isEmpty ||
      _gpios.any(
        (g) =>
            _can(g, role.mode()) ||
            (role == PinRole.button && _can(g, role.mode(toGround: false))),
      );

  void _setRole(PinRole role) => setState(() {
    _role = role;
    _refused = null;
    if (_picked != null &&
        !_gpios.any((g) => g.pin == _picked && _can(g, _mode))) {
      _picked = null;
    }
  });

  int? get _pin => _gpios.isEmpty ? int.tryParse(_typed.text.trim()) : _picked;

  Future<void> _save(Json device) async {
    final name = pinNameFor(_name.text);
    final pin = _pin;
    if (name.isEmpty || pin == null) return;
    final raw = NamedPin.rawOf(device);
    if (raw[name] is Map) {
      final old = NamedPin.ofDevice(device).firstWhere((p) => p.name == name);
      final ok = await confirm(
        context,
        title: 'Replace ${old.label}?',
        body:
            '${old.label} is ${old.description}. Saving makes it GPIO $pin '
            'and the old wiring stops working.',
        action: 'Replace',
        destructive: true,
      );
      if (!ok || !mounted) return;
    }
    final spec = NamedPin(
      name: name,
      pin: pin,
      mode: _mode,
      invert: _role == PinRole.relay && _activeLow,
    );
    setState(() {
      _saving = true;
      _refused = null;
    });
    final reply = await saveBoardPins(ref, widget.id, {
      ...raw,
      name: spec.toJson(),
    }, quiet: true);
    if (!mounted) return;
    setState(() {
      _saving = false;
      _refused = reply.failure;
    });
    if (reply.value case final saved?) Navigator.of(context).pop(saved);
  }

  @override
  Widget build(BuildContext context) {
    final device = _device;
    final info = _info?.value;
    final used = {
      if (device != null)
        for (final p in NamedPin.ofDevice(device)) p.pin: p.label,
    };
    final name = pinNameFor(_name.text);
    final pin = _pin;
    final boot = pin != null && (info?.bootPins.contains(pin) ?? false);
    final ready = device != null && name.isNotEmpty && pin != null && !_saving;
    return FormPage(
      title: 'Add a sensor or button',
      commitLabel: _saving ? 'Saving' : 'Save pin',
      commitKey: const ValueKey('pin-save'),
      onCommit: ready ? () => _save(device) : null,
      missing: _saving ? null : 'Give it a name and pick a pin first.',
      banners: [
        if (_refused case final failure?)
          OmniBanner.error(
            key: const ValueKey('pin-refused'),
            failure.issues.isEmpty
                ? failure.message
                : [
                    for (final i in failure.issues)
                      plainError('invalid', i.message),
                  ].join(' '),
          ),
      ],
      children: (context) => [
        TextField(
          key: const ValueKey('pin-name'),
          controller: _name,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(
            labelText: 'Name',
            hintText: 'Door sensor',
            helperText: name.isEmpty || name == _name.text.trim()
                ? null
                : 'Saved as $name',
          ),
          onChanged: (_) => setState(() => _refused = null),
        ),
        const OmniSectionHeader('What is wired to it?'),
        Wrap(
          spacing: OmniSpace.xs,
          children: [
            for (final r in PinRole.values)
              OmniFilterChip(
                key: ValueKey('pin-role-${r.name}'),
                label: r.label,
                selected: _role == r,
                onTap: _roleOffered(r) ? () => _setRole(r) : null,
              ),
          ],
        ),
        const OmniSectionHeader(
          'Pick a pin',
          trailingText: 'pins this board offers',
        ),
        if (_info == null)
          const OmniListSkeleton(rows: 2, rowHeight: OmniSpace.target)
        else if (_gpios.isEmpty) ...[
          const OmniBanner.warning(
            key: ValueKey('pin-no-describe'),
            'The board is not answering, so OmniFlow cannot list its pins. '
            'Type the GPIO number printed next to the pin.',
          ),
          TextField(
            key: const ValueKey('pin-number'),
            controller: _typed,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'GPIO number'),
            onChanged: (_) => setState(() => _refused = null),
          ),
        ] else
          PinGrid(
            gpios: _gpios,
            mode: _mode,
            picked: _picked,
            used: used,
            boot: info?.bootPins ?? const {},
            onPick: (p) => setState(() {
              _picked = p;
              _refused = null;
            }),
          ),
        const SizedBox(height: OmniSpace.sm),
        if (boot)
          OmniBanner.warning(
            key: const ValueKey('pin-boot-warning'),
            'GPIO $pin is a boot pin on ${boardTypeLabel(info?.board)}: it '
            'can stop the board starting if it is held the wrong way at '
            'power on. Pick another pin if one is free.',
          ),
        if (_role == PinRole.button)
          OmniCard(
            title: 'Wired to ground (press reads on)',
            trailing: Semantics(
              label: 'Wired to ground',
              child: Switch(
                key: const ValueKey('pin-to-ground'),
                value: _toGround,
                onChanged: (v) {
                  _toGround = v;
                  _setRole(_role);
                },
              ),
            ),
            child: Text(
              'Off when the button connects the pin to 3.3 V instead.',
              style: OmniText.captionOf(context),
            ),
          ),
        if (_role == PinRole.relay)
          OmniCard(
            title: 'Active low',
            trailing: Semantics(
              label: 'Active low',
              child: Switch(
                key: const ValueKey('pin-active-low'),
                value: _activeLow,
                onChanged: (v) => setState(() => _activeLow = v),
              ),
            ),
            child: Text(
              'For relay boards that switch on when the pin is low.',
              style: OmniText.captionOf(context),
            ),
          ),
      ],
    );
  }
}

/// The GPIO grid, six across. A pin that cannot do [mode] is faded and
/// cannot be picked, a pin another name uses is marked, a boot pin carries
/// an amber dot.
class PinGrid extends StatelessWidget {
  const PinGrid({
    super.key,
    required this.gpios,
    required this.mode,
    required this.picked,
    required this.used,
    required this.boot,
    required this.onPick,
  });

  final List<BoardGpio> gpios;
  final String mode;
  final int? picked;
  final Map<int, String> used;
  final Set<int> boot;
  final ValueChanged<int> onPick;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      const columns = 6;
      const gap = OmniSpace.sm;
      final width = (box.maxWidth - gap * (columns - 1)) / columns;
      return Wrap(
        key: const ValueKey('pin-grid'),
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final g in gpios)
            SizedBox(width: width, child: _cell(context, g)),
        ],
      );
    },
  );

  Widget _cell(BuildContext context, BoardGpio g) {
    final can = g.caps.contains(capabilityFor(mode));
    final user = used[g.pin];
    final enabled = can && user == null;
    final selected = picked == g.pin;
    final isBoot = boot.contains(g.pin);
    final palette = OmniPalette.of(context);
    final (bg, border, fg) = selected
        ? (palette.accent, palette.accent, palette.onAccent)
        : user != null
        ? (palette.accentSoft, palette.accentLine, palette.accent)
        : (palette.card, palette.line, OmniPalette.of(context).text);
    return Semantics(
      button: true,
      enabled: enabled,
      selected: selected,
      label: [
        'GPIO ${g.pin}',
        if (user != null) 'used by $user',
        if (!can && user == null) 'cannot do this',
        if (isBoot) 'boot pin',
      ].join(', '),
      excludeSemantics: true,
      onTap: enabled ? () => onPick(g.pin) : null,
      child: Opacity(
        opacity: can || user != null ? 1 : 0.3,
        child: Material(
          key: ValueKey('gpio-${g.pin}'),
          color: bg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(OmniShape.sm),
            side: BorderSide(color: border),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: enabled ? () => onPick(g.pin) : null,
            child: SizedBox(
              height: OmniSpace.target,
              child: Stack(
                children: [
                  Center(
                    child: Text(
                      '${g.pin}',
                      style: OmniText.label.copyWith(
                        color: fg,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w500,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  if (isBoot)
                    const Positioned(
                      top: OmniSpace.xs,
                      right: OmniSpace.xs,
                      child: StatusDot(StatusKind.warning, label: 'Boot pin'),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The word that finds [part]'s sample programs, or null for a part with
/// none.
String? sampleQueryFor(PinPart part) => switch (part) {
  PinPart.motion => 'motion',
  PinPart.button => 'button',
  PinPart.contact => 'door',
  PinPart.relay => 'relay',
  PinPart.buzzer => 'buzzer',
  PinPart.led => 'led',
  PinPart.servo => 'servo',
  PinPart.light => 'light',
  PinPart.other => null,
};

/// What a GPIO is, said once where a pin is picked, with the board's
/// pinout.
class _GpioNote extends StatelessWidget {
  const _GpioNote({required this.map});

  final BoardMap? map;

  @override
  Widget build(BuildContext context) => Padding(
    key: const ValueKey('part-gpio-note'),
    padding: const EdgeInsets.only(bottom: OmniSpace.xs),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Text(
            'The signal pin is a GPIO: a pin the board\'s program reads or '
            'switches. Each has a number printed next to it.',
            style: OmniText.captionOf(context),
          ),
        ),
        TextButton(
          key: const ValueKey('part-pinout'),
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) =>
                  map == null ? const PinoutsPage() : PinoutPage(map: map!),
            ),
          ),
          child: const Text('Pinout'),
        ),
      ],
    ),
  );
}
