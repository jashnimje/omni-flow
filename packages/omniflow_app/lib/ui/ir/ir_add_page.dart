import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../api/ir_calls.dart';
import '../../state/providers.dart';
import '../design/design.dart';
import 'ir_remote_page.dart';

Future<void> openIrAdd(BuildContext context) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    fullscreenDialog: true,
    builder: (_) => const IrAddPage(),
  ),
);

/// The kinds of things an IR remote is added for, in the order shown.
const irKinds = [
  (kind: 'tv', label: 'TV', icon: OmniIcons.tv),
  (kind: 'stb', label: 'Set-top box', icon: IrIcons.box),
  (kind: 'ac', label: 'Air conditioner', icon: IrIcons.ac),
];

/// Add, IR remote: pick what it is and the brand, then test a key. Power
/// goes out with the brand's first codeset and the user says whether the
/// device reacted; if not, the next codeset is tried. The one that worked
/// is added as an `ir_remote` thing.
class IrAddPage extends ConsumerStatefulWidget {
  const IrAddPage({super.key});

  @override
  ConsumerState<IrAddPage> createState() => _IrAddPageState();
}

class _IrAddPageState extends ConsumerState<IrAddPage> {
  var _step = 1;
  String? _kind;
  IrStatus? _status;
  String? _sender;
  List<IrBrand> _brands = const [];
  Map<String, IrCodesetView> _codesets = const {};
  IrBrand? _brand;
  var _tryIndex = 0;
  var _sent = false;
  var _busy = false;
  String? _error;
  final _name = TextEditingController();
  final _room = TextEditingController();

  @override
  void initState() {
    super.initState();
    unawaited(_loadStatus());
  }

  @override
  void dispose() {
    _name.dispose();
    _room.dispose();
    super.dispose();
  }

  Future<Json> _call(String command, Json args) =>
      ref.read(engineClientProvider).call(command, args);

  Future<void> _loadStatus() async {
    final r = await _call(IrCalls.status, const {});
    if (!mounted) return;
    setState(() {
      if (r['ok'] == true) {
        final status = IrCalls.statusOf(r);
        _status = status;
        final senders = status.senders;
        _sender =
            senders.where((s) => s.isPhone).firstOrNull?.id ??
            senders.firstOrNull?.id;
      } else {
        _error = errorMessage(r);
      }
    });
  }

  Future<void> _loadBrands() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final r = await _call(IrCalls.codesets, IrCalls.kindArgs(_kind!));
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (r['ok'] == true) {
        _brands = IrCalls.brandsOf(r);
        _codesets = IrCalls.codesetsOf(r);
        _step = 2;
      } else {
        _error = errorMessage(r);
      }
    });
  }

  IrCodesetView? get _trying {
    final brand = _brand;
    if (brand == null || _tryIndex >= brand.codesets.length) return null;
    return _codesets[brand.codesets[_tryIndex]];
  }

  void _pickBrand(IrBrand brand) => setState(() {
    _brand = brand;
    _tryIndex = 0;
    _sent = false;
    _error = null;
    if (!brand.learnOnly) _step = 3;
  });

  Future<void> _sendTest() async {
    final codeset = _trying;
    final key = codeset?.testKey;
    if (codeset == null || key == null || _sender == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final r = await _call(
      IrCalls.send,
      IrCalls.testArgs(_sender!, codeset.id, key),
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (r['ok'] == true) {
        _sent = true;
      } else {
        _error = errorMessage(r);
      }
    });
  }

  void _didNotReact() => setState(() {
    _tryIndex++;
    _sent = false;
    _error = null;
  });

  void _reacted() => setState(() {
    _name.text = _trying?.name ?? '';
    _step = 4;
  });

  Future<void> _add() async {
    final codeset = _trying;
    if (codeset == null || _sender == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final name = _name.text.trim();
    final room = _room.text.trim();
    final r = await _call(
      IrCalls.add,
      IrCalls.addArgs(
        codeset.id,
        _sender!,
        name: name.isEmpty ? null : name,
        room: room.isEmpty ? null : room,
      ),
    );
    if (!mounted) return;
    if (r['ok'] != true) {
      setState(() {
        _busy = false;
        _error = errorMessage(r);
      });
      return;
    }
    final device = r['device'];
    final id = device is Map ? '${device['id']}' : null;
    ref.invalidate(devicesProvider);
    if (id == null) {
      Navigator.of(context).pop();
      return;
    }
    await Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(builder: (_) => IrRemotePage(id: id)),
    );
  }

  String get _kindWord => switch (_kind) {
    'ac' => 'air conditioner',
    'stb' => 'set-top box',
    _ => 'TV',
  };

  String get _senderName {
    final s = _status?.senders.where((s) => s.id == _sender).firstOrNull;
    if (s == null || s.isPhone) return 'the phone';
    return s.name;
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    final trying = _trying;
    final outOfCodes = _step == 3 && _brand != null && trying == null;
    return StepFlow(
      key: const ValueKey('ir-add'),
      title: 'IR remote',
      count: 4,
      current: _step,
      state: status == null
          ? (_error != null
                ? OmniLoad.error(_error!, _loadStatus)
                : const OmniLoad.loading())
          : const OmniLoad.data(),
      heading: switch (_step) {
        1 => 'What is it?',
        2 => 'Which brand?',
        3 => outOfCodes ? 'No codes worked' : 'Test a key',
        _ => 'Name it',
      },
      why: switch (_step) {
        1 =>
          'OmniFlow sends infrared the way its own remote does, from this '
              'phone\'s IR blaster or an OmniFlow board with an IR LED.',
        3 when !outOfCodes =>
          'Point $_senderName at the $_kindWord and send '
              '${_kind == 'ac' ? 'power on' : 'power'}. Then say whether it '
              'reacted.',
        _ => null,
      },
      banners: [
        if (_step == 2 && (_brand?.learnOnly ?? false))
          OmniBanner.info(
            key: const ValueKey('ir-learn-only'),
            'OmniFlow has no codes for ${_brand!.brand} yet. Learn each key '
            'from its remote with an OmniFlow board that has an IR receiver, '
            'then this phone can send them.',
          ),
        if (outOfCodes)
          OmniBanner.warning(
            key: const ValueKey('ir-out-of-codes'),
            'None of the ${_brand!.brand} codes made it react. Check that '
            '$_senderName points at it from a few metres, or learn its '
            'remote with an OmniFlow board that has an IR receiver.',
          ),
        if (_error case final error? when status != null)
          OmniBanner.error(error, key: const ValueKey('ir-add-error')),
      ],
      onBack: switch (_step) {
        1 => null,
        _ => () => setState(() {
          _step--;
          _error = null;
          _sent = false;
        }),
      },
      primaryKey: ValueKey('ir-add-primary-$_step'),
      primaryLabel: switch (_step) {
        1 || 2 => 'Next',
        3 => outOfCodes ? 'Pick another brand' : 'It reacted',
        _ => _busy ? 'Adding' : 'Add the remote',
      },
      onPrimary: switch (_step) {
        _ when _busy => null,
        1 when _kind != null && _sender != null => _loadBrands,
        2 when _brand != null && !_brand!.learnOnly => () => setState(() {
          _step = 3;
        }),
        3 when outOfCodes => () => setState(() {
          _step = 2;
          _brand = null;
        }),
        3 when _sent => _reacted,
        4 => _add,
        _ => null,
      },
      children: (context) => switch (_step) {
        1 => _whatIsIt(status),
        2 => _brandList(),
        3 => outOfCodes ? const [] : _test(trying!),
        _ => _nameIt(),
      },
    );
  }

  List<Widget> _whatIsIt(IrStatus? status) {
    final senders = status?.senders ?? const [];
    return [
      if (status != null && !status.available)
        const OmniBanner.info(
          key: ValueKey('ir-nothing-sends'),
          'This phone has no IR blaster, and no OmniFlow board here has an '
          'IR LED. Add an IR LED to a board first.',
        ),
      for (final (i, k) in irKinds.indexed)
        OmniListRow(
          key: ValueKey('ir-kind-${k.kind}'),
          icon: k.icon,
          title: k.label,
          selected: _kind == k.kind,
          divider: i < irKinds.length - 1,
          onTap: () => setState(() => _kind = k.kind),
        ),
      if (senders.length > 1) ...[
        const OmniSectionHeader('Sent by'),
        for (final (i, s) in senders.indexed)
          OmniListRow(
            key: ValueKey('ir-sender-${s.id}'),
            icon: s.isPhone ? OmniIcons.phone : OmniIcons.board,
            title: s.isPhone ? 'This phone' : s.name,
            subtitle: s.isPhone ? 'Its IR blaster' : 'An OmniFlow board',
            selected: _sender == s.id,
            divider: i < senders.length - 1,
            onTap: () => setState(() => _sender = s.id),
          ),
      ],
    ];
  }

  List<Widget> _brandList() => [
    for (final (i, b) in _brands.indexed)
      OmniListRow(
        key: ValueKey('ir-brand-${b.brand}'),
        title: b.brand,
        subtitle: b.learnOnly
            ? 'No codes yet: learn its remote with a board'
            : b.codesets.length == 1
            ? '1 set of codes to try'
            : '${b.codesets.length} sets of codes to try',
        selected: _brand?.brand == b.brand,
        divider: i < _brands.length - 1,
        onTap: () => _pickBrand(b),
      ),
  ];

  List<Widget> _test(IrCodesetView codeset) {
    final total = _brand!.codesets.length;
    return [
      OmniListRow(
        key: const ValueKey('ir-trying'),
        icon: IrIcons.remote,
        title: codeset.name,
        subtitle: 'Codes ${_tryIndex + 1} of $total',
        divider: false,
      ),
      const SizedBox(height: OmniSpace.md),
      OmniButton(
        key: const ValueKey('ir-send-test'),
        label: _busy
            ? 'Sending'
            : _sent
            ? 'Send again'
            : _kind == 'ac'
            ? 'Send power on'
            : 'Send power',
        icon: OmniIcons.power,
        kind: _sent ? OmniButtonKind.ghost : OmniButtonKind.primary,
        onPressed: _busy ? null : _sendTest,
      ),
      if (_sent) ...[
        const SizedBox(height: OmniSpace.sm),
        OmniButton.ghost(
          key: const ValueKey('ir-did-not-react'),
          label: _tryIndex + 1 < total
              ? 'It did not react: try the next codes'
              : 'It did not react',
          onPressed: _busy ? null : _didNotReact,
        ),
      ],
    ];
  }

  List<Widget> _nameIt() => [
    TextField(
      key: const ValueKey('ir-name'),
      controller: _name,
      decoration: const InputDecoration(labelText: 'Name'),
    ),
    const SizedBox(height: OmniSpace.md),
    TextField(
      key: const ValueKey('ir-room'),
      controller: _room,
      decoration: const InputDecoration(labelText: 'Room (optional)'),
    ),
  ];
}

/// The Add page's row for an IR remote. It shows only when something here
/// can send infrared: this phone's IR blaster, or an OmniFlow board with
/// an IR LED.
class IrAddEntry extends ConsumerStatefulWidget {
  const IrAddEntry({super.key, this.divider = true});

  final bool divider;

  @override
  ConsumerState<IrAddEntry> createState() => _IrAddEntryState();
}

class _IrAddEntryState extends ConsumerState<IrAddEntry> {
  bool? _available;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final r = await ref
        .read(engineClientProvider)
        .call(IrCalls.status, const {});
    if (!mounted) return;
    setState(
      () => _available = r['ok'] == true && IrCalls.statusOf(r).available,
    );
  }

  @override
  Widget build(BuildContext context) => _available != true
      ? const SizedBox.shrink(key: ValueKey('ir-add-hidden'))
      : OmniListRow(
          key: const ValueKey('ir-add-entry'),
          icon: IrIcons.remote,
          title: 'IR remote',
          subtitle: 'A TV, set-top box or air conditioner, by infrared',
          chevron: true,
          divider: widget.divider,
          onTap: () => openIrAdd(context),
        );
}
