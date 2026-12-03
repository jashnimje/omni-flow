import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../api/engine_client.dart';
import '../../state/providers.dart' show errorMessage;
import '../../api/screen_calls.dart';
import '../../service/ble.dart';
import '../../tools/terminal/terminal_text.dart';
import '../design/design.dart';
import 'plotter.dart';
import 'tool_providers.dart';

/// Where a terminal's bytes come from and go to: a serial port the engine
/// holds, or a BLE UART link.
abstract class TerminalSource {
  /// Opens it at [baud]. Returns the words to show when it did not open.
  Future<String?> open(int baud);

  Stream<List<int>> get incoming;

  /// Why it stopped, once.
  Stream<String> get ended;

  /// Sends [bytes]. Returns the words to show when it failed.
  Future<String?> send(List<int> bytes);

  /// Whether the speed means anything (not for BLE or Bluetooth serial).
  bool get hasBaud;

  /// Whether DTR and RTS can restart the board.
  bool get canReset;

  Future<String?> setBaud(int baud);

  /// Restarts the board with its EN line, as its RESET button does.
  Future<String?> reset();

  Future<void> close();
}

/// A serial port through the engine's `serial.*` commands.
class EngineSerialSource extends TerminalSource {
  EngineSerialSource(this._engine, this.port, {this.bluetooth = false});

  final EngineClient _engine;
  final String port;

  /// A Bluetooth serial port: no speed and no reset lines.
  final bool bluetooth;
  final _incoming = StreamController<List<int>>.broadcast();
  final _ended = StreamController<String>.broadcast();
  StreamSubscription<Map<String, Object?>>? _events;

  @override
  Stream<List<int>> get incoming => _incoming.stream;

  @override
  Stream<String> get ended => _ended.stream;

  @override
  bool get hasBaud => !bluetooth;

  @override
  bool get canReset => !bluetooth;

  @override
  Future<String?> open(int baud) async {
    _events ??= _engine.events.where((e) => e['port'] == port).listen((e) {
      switch (e['event']) {
        case SerialCalls.data:
          _incoming.add(base64.decode('${e['data']}'));
        case SerialCalls.closed:
          if (e['reason'] != 'opened again' && e['reason'] != 'closed') {
            _ended.add(_why('${e['reason']}'));
          }
      }
    });
    final r = await _engine.call(SerialCalls.open, {
      'port': port,
      'baud': baud,
    });
    return r['ok'] == true ? null : errorMessage(r);
  }

  static String _why(String reason) => reason == 'the port went away'
      ? 'The board went away. Check the cable, then open it again.'
      : 'The port closed.';

  @override
  Future<String?> send(List<int> bytes) async {
    final r = await _engine.call(SerialCalls.write, {
      'port': port,
      'data': base64.encode(bytes),
    });
    return r['ok'] == true ? null : errorMessage(r);
  }

  @override
  Future<String?> setBaud(int baud) async {
    final r = await _engine.call(SerialCalls.set, {'port': port, 'baud': baud});
    return r['ok'] == true ? null : errorMessage(r);
  }

  @override
  Future<String?> reset() async {
    // EN low, then high, with GPIO0 left high so the board runs its
    // program rather than its bootloader.
    var r = await _engine.call(SerialCalls.set, {
      'port': port,
      'dtr': false,
      'rts': true,
    });
    if (r['ok'] != true) return errorMessage(r);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    r = await _engine.call(SerialCalls.set, {'port': port, 'rts': false});
    return r['ok'] == true ? null : errorMessage(r);
  }

  @override
  Future<void> close() async {
    final closing = _engine.call(SerialCalls.close, {'port': port});
    await _events?.cancel();
    await closing;
    await _incoming.close();
    await _ended.close();
  }
}

/// A board's UART service over BLE.
class BleUartSource extends TerminalSource {
  BleUartSource(this._radio, this.id);

  final BleRadio _radio;
  final String id;
  BleUartLink? _link;
  final _incoming = StreamController<List<int>>.broadcast();
  final _ended = StreamController<String>.broadcast();
  StreamSubscription<List<int>>? _sub;

  @override
  Stream<List<int>> get incoming => _incoming.stream;

  @override
  Stream<String> get ended => _ended.stream;

  @override
  bool get hasBaud => false;

  @override
  bool get canReset => false;

  @override
  Future<String?> open(int baud) async {
    try {
      final link = _link = await _radio.connectUart(id);
      _sub = link.input.listen(
        _incoming.add,
        onDone: () => _ended.add('The board went out of reach.'),
      );
      return null;
    } on Object catch (e) {
      return 'Could not connect: ${'$e'.replaceFirst('Bad state: ', '')}. '
          'Move closer and try again.';
    }
  }

  @override
  Future<String?> send(List<int> bytes) async {
    try {
      await _link?.write(bytes);
      return null;
    } on Object {
      return 'The board did not take that. It may be out of reach.';
    }
  }

  @override
  Future<String?> setBaud(int baud) async => null;

  @override
  Future<String?> reset() async => null;

  @override
  Future<void> close() async {
    await _sub?.cancel();
    await _link?.close();
    await _incoming.close();
    await _ended.close();
  }
}

/// The terminal: what the board says, line by line or as a chart, a line
/// to send with the chosen ending, saved commands, and the log to share.
class TerminalScreen extends ConsumerStatefulWidget {
  const TerminalScreen({
    super.key,
    required this.title,
    required this.source,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final TerminalSource source;

  @override
  ConsumerState<TerminalScreen> createState() => _TerminalScreenState();
}

class _TerminalScreenState extends ConsumerState<TerminalScreen> {
  final _buffer = TerminalBuffer();
  final _plot = PlotData();
  final _input = TextEditingController();
  final _scroll = ScrollController();
  TerminalPrefs? _prefs;
  var _opening = true;
  var _plotting = false;
  var _paused = false;
  String? _error;
  String? _ended;
  final _subs = <StreamSubscription<Object?>>[];

  TerminalSource get _source => widget.source;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    final prefs = await ref.read(terminalPrefsStoreProvider).load();
    _subs
      ..add(_source.incoming.listen(_onBytes))
      ..add(
        _source.ended.listen((why) {
          if (mounted) setState(() => _ended = why);
        }),
      );
    final error = await _source.open(prefs.baud);
    if (!mounted) return;
    setState(() {
      _prefs = prefs;
      _opening = false;
      _error = error;
    });
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    unawaited(_source.close());
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onBytes(List<int> bytes) {
    if (_paused || !mounted) return;
    final lines = _buffer.receive(bytes, DateTime.now());
    for (final l in lines) {
      _plot.add(l.text);
    }
    setState(() {});
    _followEnd();
  }

  void _followEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  Future<void> _savePrefs(TerminalPrefs prefs) async {
    setState(() => _prefs = prefs);
    await ref.read(terminalPrefsStoreProvider).save(prefs);
  }

  Future<void> _send(String text) async {
    final prefs = _prefs ?? const TerminalPrefs();
    List<int> bytes;
    if (prefs.hex) {
      final parsed = parseHex(text);
      if (parsed == null) {
        setState(() => _error = 'Type bytes as hex, like 48 65 6C 6C 6F.');
        return;
      }
      bytes = parsed;
    } else {
      bytes = utf8.encode('$text${prefs.ending.text}');
    }
    final error = await _source.send(bytes);
    if (!mounted) return;
    setState(() {
      _error = error;
      if (error == null) _buffer.sent(bytes, DateTime.now());
    });
    _followEnd();
  }

  Future<void> _sendTyped() async {
    final text = _input.text;
    if (text.isEmpty && (_prefs?.hex ?? false)) return;
    _input.clear();
    await _send(text);
  }

  Future<void> _share() => ref.read(shareTextProvider)(
    terminalLog(
      _buffer.all,
      timestamps: _prefs?.timestamps ?? true,
      hex: _prefs?.hex ?? false,
    ),
    '${widget.title} log',
  );

  Future<void> _reset() async {
    final error = await _source.reset();
    if (mounted) setState(() => _error = error);
  }

  Future<void> _openSettings() async {
    final prefs = _prefs;
    if (prefs == null) return;
    final next = await SheetTemplate.show<TerminalPrefs>(
      context,
      builder: (_) =>
          _TerminalSettingsSheet(prefs: prefs, hasBaud: _source.hasBaud),
    );
    if (next == null || !mounted) return;
    if (next.baud != prefs.baud && _source.hasBaud) {
      final error = await _source.setBaud(next.baud);
      if (mounted) setState(() => _error = error);
    }
    await _savePrefs(next);
  }

  Future<void> _addSaved() async {
    final text = await showPromptSheet(
      context,
      title: 'Save a command',
      label: 'What to send',
      message: 'It is kept here as a button, sent with the line ending.',
    );
    if (text == null || text.isEmpty || !mounted) return;
    final prefs = _prefs ?? const TerminalPrefs();
    await _savePrefs(
      prefs.copyWith(
        saved: [
          ...prefs.saved,
          (
            label: text.length > 16 ? '${text.substring(0, 16)}…' : text,
            text: text,
          ),
        ],
      ),
    );
  }

  Future<void> _removeSaved(SavedCommand c) async {
    final ok = await confirm(
      context,
      title: 'Remove "${c.label}"?',
      body: 'The button goes. You can save it again any time.',
      action: 'Remove',
      destructive: true,
    );
    if (!ok || !mounted) return;
    final prefs = _prefs ?? const TerminalPrefs();
    await _savePrefs(prefs.copyWith(saved: [...prefs.saved]..remove(c)));
  }

  @override
  Widget build(BuildContext context) {
    final prefs = _prefs ?? const TerminalPrefs();
    final lines = _buffer.all;
    return ListPage.custom(
      title: widget.title,
      state: OmniLoad.flags(loading: _opening),
      actions: [
        OmniIconAction(
          key: const ValueKey('term-plot'),
          icon: _plotting ? OmniIcons.terminal : OmniIcons.gauge,
          label: _plotting ? 'Show the text' : 'Show the plotter',
          selected: _plotting,
          onPressed: () => setState(() => _plotting = !_plotting),
        ),
        OmniIconAction(
          key: const ValueKey('term-settings'),
          icon: OmniIcons.tune,
          label: 'Terminal settings',
          onPressed: _openSettings,
        ),
        PopupMenuButton<String>(
          key: const ValueKey('term-more'),
          tooltip: 'More',
          icon: const Icon(OmniIcons.more),
          onSelected: (v) => switch (v) {
            'share' => _share(),
            'clear' => setState(() {
              _buffer.clear();
              _plot.clear();
            }),
            'pause' => setState(() => _paused = !_paused),
            'reset' => _reset(),
            _ => null,
          },
          itemBuilder: (_) => [
            const PopupMenuItem(
              key: ValueKey('term-share'),
              value: 'share',
              child: Text('Share the log'),
            ),
            PopupMenuItem(
              key: const ValueKey('term-pause'),
              value: 'pause',
              child: Text(_paused ? 'Carry on' : 'Pause'),
            ),
            const PopupMenuItem(
              key: ValueKey('term-clear'),
              value: 'clear',
              child: Text('Clear'),
            ),
            if (_source.canReset)
              const PopupMenuItem(
                key: ValueKey('term-reset'),
                value: 'reset',
                child: Text('Restart the board'),
              ),
          ],
        ),
      ],
      banners: [
        if (_error case final e?)
          OmniBanner.error(
            e,
            key: const ValueKey('term-error'),
            onClose: () => setState(() => _error = null),
          ),
        if (_ended case final e?)
          OmniBanner.warning(e, key: const ValueKey('term-ended')),
      ],
      bottom: _inputBar(context, prefs),
      body: (context, padding) => _plotting
          ? ListView(
              padding: padding,
              children: [
                Text(_subtitle(prefs), style: OmniText.captionOf(context)),
                const SizedBox(height: OmniSpace.sm),
                Plotter(data: _plot),
              ],
            )
          : ListView.builder(
              key: const ValueKey('term-lines'),
              controller: _scroll,
              padding: padding,
              itemCount: lines.length + 1,
              itemBuilder: (context, i) => i == 0
                  ? Padding(
                      padding: const EdgeInsets.only(bottom: OmniSpace.sm),
                      child: Text(
                        lines.isEmpty
                            ? '${_subtitle(prefs)}. Nothing has come in yet.'
                            : _subtitle(prefs),
                        key: const ValueKey('term-status'),
                        style: OmniText.captionOf(context),
                      ),
                    )
                  : _LineRow(lines[i - 1], prefs: prefs),
            ),
    );
  }

  String _subtitle(TerminalPrefs prefs) => [
    ?widget.subtitle,
    if (_source.hasBaud) '${prefs.baud} baud',
    if (_paused) 'Paused',
  ].join(', ');

  Widget _inputBar(BuildContext context, TerminalPrefs prefs) {
    final palette = OmniPalette.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final (i, c) in prefs.saved.indexed)
                Padding(
                  padding: const EdgeInsets.only(right: OmniSpace.sm),
                  child: GestureDetector(
                    onLongPress: () => _removeSaved(c),
                    child: OmniFilterChip(
                      key: ValueKey('term-saved-$i'),
                      label: c.label,
                      onTap: () => _send(c.text),
                    ),
                  ),
                ),
              OmniFilterChip(
                key: const ValueKey('term-save-command'),
                label: 'Save a command',
                icon: OmniIcons.add,
                onTap: _addSaved,
              ),
            ],
          ),
        ),
        const SizedBox(height: OmniSpace.sm),
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey('term-input'),
                controller: _input,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _sendTyped(),
                style: _mono(context),
                decoration: InputDecoration(
                  hintText: prefs.hex
                      ? 'Bytes as hex, 48 65 6C'
                      : 'Send a line',
                  helperText: prefs.hex
                      ? 'Sent as bytes'
                      : 'Ends with ${prefs.ending.label.toLowerCase()}',
                ),
              ),
            ),
            const SizedBox(width: OmniSpace.sm),
            OmniIconAction(
              key: const ValueKey('term-send'),
              icon: OmniIcons.enter,
              label: 'Send',
              color: palette.accent,
              onPressed: _sendTyped,
            ),
          ],
        ),
      ],
    );
  }
}

TextStyle _mono(BuildContext context) => OmniText.bodySmall.copyWith(
  fontFamily: 'monospace',
  fontFamilyFallback: const ['Menlo', 'Consolas', 'Roboto Mono', 'Courier'],
);

class _LineRow extends StatelessWidget {
  const _LineRow(this.line, {required this.prefs});

  final TerminalLine line;
  final TerminalPrefs prefs;

  @override
  Widget build(BuildContext context) {
    final palette = OmniPalette.of(context);
    final text = prefs.hex ? line.hex : line.text;
    return Semantics(
      label: '${line.sent ? 'Sent' : 'Received'} ${line.text}',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: SelectableText.rich(
          TextSpan(
            children: [
              if (prefs.timestamps)
                TextSpan(
                  text: '${timeOf(line.at)}  ',
                  style: TextStyle(color: palette.muted),
                ),
              TextSpan(
                text: line.sent ? '> ' : '',
                style: TextStyle(color: palette.accent),
              ),
              TextSpan(
                text: text,
                style: TextStyle(
                  color: line.sent ? palette.accent : palette.text,
                ),
              ),
            ],
          ),
          style: _mono(context),
        ),
      ),
    );
  }
}

/// Speed, line ending, hex view and times.
class _TerminalSettingsSheet extends StatefulWidget {
  const _TerminalSettingsSheet({required this.prefs, required this.hasBaud});

  final TerminalPrefs prefs;
  final bool hasBaud;

  @override
  State<_TerminalSettingsSheet> createState() => _TerminalSettingsSheetState();
}

class _TerminalSettingsSheetState extends State<_TerminalSettingsSheet> {
  late var _prefs = widget.prefs;

  static const _bauds = [
    300,
    1200,
    2400,
    4800,
    9600,
    19200,
    38400,
    57600,
    74880,
    115200,
    230400,
    250000,
    460800,
    921600,
  ];

  @override
  Widget build(BuildContext context) => SheetTemplate(
    title: 'Terminal settings',
    primaryLabel: 'Done',
    primaryKey: const ValueKey('term-settings-done'),
    onPrimary: () => Navigator.of(context).pop(_prefs),
    children: (context) => [
      if (widget.hasBaud) ...[
        const OmniSectionHeader('Speed'),
        Text(
          'Pick the speed the board\'s sketch sets with Serial.begin. Most '
          'use 115200.',
          style: OmniText.captionOf(context),
        ),
        const SizedBox(height: OmniSpace.sm),
        Wrap(
          spacing: OmniSpace.sm,
          runSpacing: OmniSpace.sm,
          children: [
            for (final b in _bauds)
              OmniFilterChip(
                key: ValueKey('term-baud-$b'),
                label: '$b',
                selected: _prefs.baud == b,
                onTap: () => setState(() => _prefs = _prefs.copyWith(baud: b)),
              ),
          ],
        ),
      ],
      const OmniSectionHeader('Line ending'),
      for (final e in LineEnding.values)
        OmniListRow(
          key: ValueKey('term-ending-${e.name}'),
          title: e.label,
          trailing: _prefs.ending == e
              ? Icon(OmniIcons.check, color: OmniPalette.of(context).accent)
              : null,
          onTap: () => setState(() => _prefs = _prefs.copyWith(ending: e)),
        ),
      const OmniSectionHeader('Show'),
      OmniListRow(
        key: const ValueKey('term-hex'),
        title: 'Bytes as hex',
        subtitle: 'For boards that send data, not text',
        trailing: Switch(
          value: _prefs.hex,
          onChanged: (v) => setState(() => _prefs = _prefs.copyWith(hex: v)),
        ),
      ),
      OmniListRow(
        key: const ValueKey('term-times'),
        title: 'The time of each line',
        divider: false,
        trailing: Switch(
          value: _prefs.timestamps,
          onChanged: (v) =>
              setState(() => _prefs = _prefs.copyWith(timestamps: v)),
        ),
      ),
    ],
  );
}

/// Copies [text] and says so.
Future<void> copyText(BuildContext context, String text, String what) async {
  await Clipboard.setData(ClipboardData(text: text));
  if (!context.mounted) return;
  ScaffoldMessenger.maybeOf(context)
      ?.showSnackBar(SnackBar(content: Text('$what copied')));
}
