import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../api/ir_calls.dart';
import '../../state/providers.dart';
import '../design/design.dart';
import '../tv/tv_widgets.dart';

/// The icons the IR screens add.
abstract final class IrIcons {
  static const remote = OmniIcons.remote;
  static const ac = Symbols.ac_unit_rounded;
  static const box = Symbols.router_rounded;
  static const minus = Symbols.remove_rounded;
  static const plus = Symbols.add_rounded;
}

Future<void> openIrRemote(BuildContext context, String id) =>
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => IrRemotePage(id: id)));

/// An IR remote thing: a TV or set-top box's keys from its codeset, or an
/// air conditioner's power, temperature, mode, fan and swing. Each tap
/// sends through the thing's sender (the phone's IR blaster or a board).
class IrRemotePage extends ConsumerStatefulWidget {
  const IrRemotePage({super.key, required this.id});

  final String id;

  @override
  ConsumerState<IrRemotePage> createState() => _IrRemotePageState();
}

class _IrRemotePageState extends ConsumerState<IrRemotePage> {
  IrRemoteView? _remote;
  String? _loadError;

  /// The AC state as last sent, shown at once while the next send runs.
  Json? _ac;
  var _sending = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<Json> _call(String command, Json args) =>
      ref.read(engineClientProvider).call(command, args);

  Future<void> _load() async {
    final r = await _call(IrCalls.remote, IrCalls.idArgs(widget.id));
    if (!mounted) return;
    setState(() {
      if (r['ok'] == true) {
        _remote = IrCalls.remoteOf(r);
        _ac = _remote!.ac?.state;
        _loadError = null;
      } else {
        _loadError = errorMessage(r);
      }
    });
  }

  Future<void> _key(String key) async {
    final r = await _call(IrCalls.send, IrCalls.keyArgs(widget.id, key));
    if (r['ok'] != true && mounted) showMessage(errorMessage(r));
  }

  Future<void> _setAc({
    bool? power,
    String? mode,
    int? temperature,
    String? fan,
    bool? swing,
  }) async {
    if (_sending) return;
    final before = _ac;
    setState(() {
      _sending = true;
      _ac = {
        ...?before,
        // Any setting turns an AC that is off on, as its remote does.
        'power': power ?? true,
        'mode': ?mode,
        'temperature': ?temperature,
        'fan': ?fan,
        'swing': ?swing,
      };
    });
    final r = await _call(
      IrCalls.ac,
      IrCalls.acArgs(
        widget.id,
        power: power,
        mode: mode,
        temperature: temperature,
        fan: fan,
        swing: swing,
      ),
    );
    if (!mounted) return;
    setState(() {
      _sending = false;
      if (r['ok'] == true && r['ac'] is Map) {
        _ac = Json.from(r['ac'] as Map);
      } else if (r['ok'] != true) {
        _ac = before;
      }
    });
    if (r['ok'] != true) showMessage(errorMessage(r));
  }

  @override
  Widget build(BuildContext context) {
    final remote = _remote;
    final ac = remote?.ac;
    return DetailPage(
      key: const ValueKey('ir-remote-page'),
      title: remote?.name ?? 'Remote',
      state: remote != null
          ? const OmniLoad.data()
          : _loadError != null
          ? OmniLoad.error(_loadError!, _load)
          : const OmniLoad.loading(),
      banners: [
        if (remote?.senderProblem case final problem?)
          OmniBanner.warning(problem, key: const ValueKey('ir-sender-problem')),
      ],
      hero: remote == null
          ? null
          : ac != null
          ? _AcHero(
              state: _ac ?? ac.state,
              codeset: '${remote.codeset['name']}',
              onPower: _sending
                  ? null
                  : () => _setAc(power: _ac?['power'] != true),
            )
          : OmniHeroCard(
              key: const ValueKey('ir-remote-hero'),
              icon: remote.codeset['kind'] == 'stb'
                  ? IrIcons.box
                  : OmniIcons.tv,
              title: '${remote.codeset['name']}',
              subtitle: 'Point the phone at it. Each key sends infrared.',
            ),
      children: (context) => remote == null
          ? const []
          : ac != null
          ? _acControls(context, ac, _ac ?? ac.state)
          : _keys(context, remote),
    );
  }

  Widget _button(String key, String label, {IconData? icon, String? text}) =>
      TvKeyButton(
        key: ValueKey('ir-key-$key'),
        label: label,
        icon: icon,
        text: text,
        showLabel: icon == null || text != null,
        onTap: () => _key(key),
      );

  static const _icons = <String, IconData>{
    'power': OmniIcons.power,
    'power_on': OmniIcons.power,
    'power_off': OmniIcons.power,
    'input': TvIcons.input,
    'home': OmniIcons.home,
    'menu': TvIcons.menu,
    'up': TvIcons.up,
    'down': TvIcons.down,
    'left': TvIcons.left,
    'right': TvIcons.right,
    'back': TvIcons.back,
    'info': TvIcons.info,
    'mute': TvIcons.volumeOff,
  };

  List<Widget> _keys(BuildContext context, IrRemoteView remote) {
    final keys = remote.keys;
    Widget? key(String k, {String? text}) => keys.containsKey(k)
        ? _button(k, keys[k]!, icon: _icons[k], text: text)
        : null;
    List<Widget> some(List<Widget?> ws) => [for (final w in ws) ?w];
    final top = some([
      key('power', text: 'Power'),
      key('power_on', text: 'On'),
      key('power_off', text: 'Off'),
      key('input', text: 'Input'),
    ]);
    final pad = keys.containsKey('ok');
    final nav = some([
      key('back', text: 'Back'),
      key('home', text: 'Home'),
      key('menu', text: 'Menu'),
      key('exit'),
      key('info', text: 'Info'),
    ]);
    final sound = some([
      key('volume_down', text: 'Vol −'),
      key('mute'),
      key('volume_up', text: 'Vol +'),
      key('channel_down', text: 'Ch −'),
      key('channel_up', text: 'Ch +'),
    ]);
    final known = {
      'power', 'power_on', 'power_off', 'input', 'up', 'down', 'left', //
      'right', 'ok', 'back', 'home', 'menu', 'exit', 'info', 'volume_down',
      'mute', 'volume_up', 'channel_down', 'channel_up',
      for (var d = 0; d <= 9; d++) 'digit_$d',
    };
    final learned = [
      for (final MapEntry(:key, :value) in keys.entries)
        if (!known.contains(key)) _button(key, value),
    ];
    return [
      if (top.isNotEmpty) TvKeyGrid(columns: top.length, children: top),
      if (pad) ...[
        const SizedBox(height: OmniSpace.lg),
        _DPad(
          up: key('up'),
          down: key('down'),
          left: key('left'),
          right: key('right'),
          ok: key('ok')!,
        ),
      ],
      if (nav.isNotEmpty) ...[
        const SizedBox(height: OmniSpace.lg),
        TvKeyGrid(columns: nav.length.clamp(1, 5), children: nav),
      ],
      if (sound.isNotEmpty) ...[
        const SizedBox(height: OmniSpace.sm),
        TvKeyGrid(columns: sound.length.clamp(1, 5), children: sound),
      ],
      if (remote.digits) ...[
        const OmniSectionHeader('Numbers'),
        TvKeyGrid(
          columns: 3,
          children: [
            for (final d in [1, 2, 3, 4, 5, 6, 7, 8, 9]) key('digit_$d')!,
            const SizedBox(),
            key('digit_0')!,
            const SizedBox(),
          ],
        ),
      ],
      if (learned.isNotEmpty) ...[
        const OmniSectionHeader('Learned buttons'),
        TvKeyGrid(columns: 2, children: learned),
      ],
    ];
  }

  static String _words(String value) =>
      value.isEmpty ? value : value[0].toUpperCase() + value.substring(1);

  List<Widget> _acControls(BuildContext context, IrAcView ac, Json state) {
    final temperature = state['temperature'] as int? ?? ac.temperature;
    final mode = '${state['mode'] ?? ac.mode}';
    final fan = '${state['fan'] ?? ac.fan}';
    final swing = state['swing'] == true;
    final busy = _sending;
    return [
      const OmniSectionHeader('Temperature'),
      Row(
        children: [
          Expanded(
            child: TvKeyButton(
              key: const ValueKey('ir-ac-colder'),
              label: 'Colder',
              icon: IrIcons.minus,
              showLabel: false,
              height: OmniSpace.targetLarge,
              onTap: busy || temperature <= ac.minTemperature
                  ? null
                  : () => _setAc(temperature: temperature - 1),
            ),
          ),
          Expanded(
            flex: 2,
            child: Center(
              child: Text(
                '$temperature °C',
                key: const ValueKey('ir-ac-temperature'),
                style: OmniText.headlineMedium.copyWith(
                  color: OmniPalette.of(context).text,
                ),
              ),
            ),
          ),
          Expanded(
            child: TvKeyButton(
              key: const ValueKey('ir-ac-warmer'),
              label: 'Warmer',
              icon: IrIcons.plus,
              showLabel: false,
              height: OmniSpace.targetLarge,
              onTap: busy || temperature >= ac.maxTemperature
                  ? null
                  : () => _setAc(temperature: temperature + 1),
            ),
          ),
        ],
      ),
      const OmniSectionHeader('Mode'),
      OmniSegmented<String>(
        key: const ValueKey('ir-ac-mode'),
        segments: [
          for (final m in ac.modes)
            OmniSegment(m, _words(m), key: ValueKey('ir-ac-mode-$m')),
        ],
        selected: mode,
        onChanged: (m) {
          if (!busy && m != mode) unawaited(_setAc(mode: m));
        },
      ),
      const OmniSectionHeader('Fan'),
      OmniSegmented<String>(
        key: const ValueKey('ir-ac-fan'),
        segments: [
          for (final f in ac.fans)
            OmniSegment(f, _words(f), key: ValueKey('ir-ac-fan-$f')),
        ],
        selected: fan,
        onChanged: (f) {
          if (!busy && f != fan) unawaited(_setAc(fan: f));
        },
      ),
      OmniListRow(
        key: const ValueKey('ir-ac-swing'),
        icon: Symbols.swap_vert_rounded,
        title: 'Swing',
        subtitle: 'The vanes move up and down',
        divider: false,
        trailing: Switch(
          value: swing,
          onChanged: busy ? null : (on) => _setAc(swing: on),
        ),
      ),
      Padding(
        padding: const EdgeInsets.only(top: OmniSpace.sm),
        child: Text(
          'An air conditioner does not answer back, so this shows what '
          'OmniFlow last sent.',
          style: OmniText.captionOf(context),
        ),
      ),
    ];
  }
}

/// The AC's power and what it is set to, at a glance.
class _AcHero extends StatelessWidget {
  const _AcHero({
    required this.state,
    required this.codeset,
    required this.onPower,
  });

  final Json state;
  final String codeset;
  final VoidCallback? onPower;

  @override
  Widget build(BuildContext context) {
    final on = state['power'] == true;
    return OmniHeroCard(
      key: const ValueKey('ir-ac-hero'),
      icon: IrIcons.ac,
      title: on ? '${state['temperature'] ?? 24} °C' : 'Off',
      subtitle: on
          ? '${_IrRemotePageState._words('${state['mode'] ?? 'cool'}')}, '
                'fan ${state['fan'] ?? 'auto'}'
          : codeset,
      trailing: OmniPowerButton(
        key: const ValueKey('ir-ac-power'),
        on: on,
        size: 56,
        onPressed: onPower,
      ),
    );
  }
}

/// Up, down, left, right around OK, in a plus.
class _DPad extends StatelessWidget {
  const _DPad({required this.ok, this.up, this.down, this.left, this.right});

  final Widget ok;
  final Widget? up;
  final Widget? down;
  final Widget? left;
  final Widget? right;

  @override
  Widget build(BuildContext context) {
    Widget cell(Widget? w) => Expanded(child: w ?? const SizedBox());
    return Column(
      children: [
        Row(children: [cell(null), cell(up), cell(null)]),
        const SizedBox(height: OmniSpace.sm),
        Row(
          children: [
            cell(left),
            const SizedBox(width: OmniSpace.sm),
            cell(ok),
            const SizedBox(width: OmniSpace.sm),
            cell(right),
          ],
        ),
        const SizedBox(height: OmniSpace.sm),
        Row(children: [cell(null), cell(down), cell(null)]),
      ],
    );
  }
}
