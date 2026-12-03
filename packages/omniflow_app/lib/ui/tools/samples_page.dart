import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../tools/samples/sample_index.dart';
import '../boards/board_maps.dart';
import '../design/design.dart';
import 'sample_flash.dart';
import 'terminal_screen.dart' show copyText;
import 'tool_providers.dart';

/// The sample programs: search them, read what each needs and how to wire
/// it, see its code, and put it on a board.
class SamplesPage extends ConsumerStatefulWidget {
  const SamplesPage({super.key, this.initialQuery = ''});

  /// What the search starts with, such as "motion" from a part's page.
  final String initialQuery;

  @override
  ConsumerState<SamplesPage> createState() => _SamplesPageState();
}

class _SamplesPageState extends ConsumerState<SamplesPage> {
  late final _query = TextEditingController(text: widget.initialQuery);
  String? _category;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final samples = ref.watch(samplesProvider);
    final all = samples.value ?? const <Sample>[];
    final shown = [
      for (final s in all)
        if ((_category == null || s.category == _category) &&
            s.matches(_query.text))
          s,
    ];
    return ListPage.builder(
      title: 'Sample programs',
      search: TextField(
        key: const ValueKey('samples-search'),
        controller: _query,
        onChanged: (_) => setState(() {}),
        decoration: const InputDecoration(
          hintText: 'Search, like temperature or relay',
          prefixIcon: Icon(OmniIcons.search),
        ),
      ),
      filters: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final c in [null, ...sampleCategories(all)])
              Padding(
                padding: const EdgeInsets.only(right: OmniSpace.sm),
                child: OmniFilterChip(
                  key: ValueKey('samples-cat-${c ?? 'all'}'),
                  label: c ?? 'All',
                  count: c == null
                      ? all.length
                      : all.where((s) => s.category == c).length,
                  selected: _category == c,
                  onTap: () => setState(() => _category = c),
                ),
              ),
          ],
        ),
      ),
      state: OmniLoad.of(
        samples,
        isEmpty: (_) => shown.isEmpty,
        error: 'The samples did not load.',
      ),
      empty: const OmniEmptyState(
        key: ValueKey('samples-none'),
        icon: OmniIcons.search,
        title: 'Nothing matches',
        compact: true,
      ),
      itemCount: shown.length,
      itemBuilder: (context, i) {
        final s = shown[i];
        return OmniListRow(
          key: ValueKey('sample-${s.id}'),
          icon: _iconOf(s.category),
          title: s.title,
          subtitle: s.summary,
          subtitleLines: 2,
          chevron: true,
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => SamplePage(sample: s)),
          ),
        );
      },
    );
  }
}

IconData _iconOf(String category) => switch (category) {
  'Sensors' => OmniIcons.sensor,
  'Outputs' => OmniIcons.light,
  'Displays' => OmniIcons.screen,
  'Wireless' => OmniIcons.wifi,
  'Power' => OmniIcons.power,
  _ => OmniIcons.board,
};

/// One sample: what it does, its parts and libraries, the wiring for the
/// chosen board, its code, and Install on board.
class SamplePage extends ConsumerStatefulWidget {
  const SamplePage({super.key, required this.sample});

  final Sample sample;

  @override
  ConsumerState<SamplePage> createState() => _SamplePageState();
}

class _SamplePageState extends ConsumerState<SamplePage> {
  late var _board = widget.sample.boards.first;

  Sample get _s => widget.sample;

  @override
  Widget build(BuildContext context) {
    final wires = _s.wiring[_board] ?? const [];
    final map = boardMapFor(_board);
    final libraries = _s.librariesFor(_board);
    final canFlash = ref.watch(flashRouteProvider) != FlashRoute.none;
    return DetailPage(
      title: _s.title,
      hero: OmniHeroCard(
        title: _s.title,
        subtitle: _s.summary,
        icon: _iconOf(_s.category),
      ),
      bottom: OmniActionBar(
        secondary: OmniButton.ghost(
          key: const ValueKey('sample-code'),
          label: 'See the code',
          icon: OmniIcons.terminal,
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => SampleCodePage(sample: _s)),
          ),
        ),
        primary: OmniButton(
          key: const ValueKey('sample-flash'),
          label: 'Install on board',
          icon: OmniIcons.upload,
          onPressed: canFlash
              ? () => showSampleFlashSheet(context, sample: _s, board: _board)
              : null,
        ),
        missing: canFlash
            ? null
            : 'An iPhone cannot write to a board. Copy the code to a computer.',
      ),
      children: (context) => [
        Text(_s.about, style: OmniText.body),
        const OmniSectionHeader('Board'),
        OmniSegmented<String>(
          segments: [
            for (final b in _s.boards)
              OmniSegment(
                b,
                sampleBoards[b]?.name ?? b,
                key: ValueKey('sample-board-$b'),
              ),
          ],
          selected: _board,
          onChanged: (b) => setState(() => _board = b),
        ),
        if (_s.wifi)
          Padding(
            padding: const EdgeInsets.only(top: OmniSpace.md),
            child: OmniBanner.info(
              'Put your Wi-Fi name and password at the top of the code before '
              'it is built. The ready-built copy has none, so it only prints '
              'that it cannot join.',
              key: const ValueKey('sample-wifi-note'),
            ),
          ),
        const OmniSectionHeader('Parts'),
        if (_s.parts.isEmpty)
          Text('Nothing but the board.', style: OmniText.captionOf(context)),
        for (final p in _s.parts)
          OmniListRow(title: p, icon: OmniIcons.handyman, divider: false),
        OmniSectionHeader(
          'Wiring on the ${sampleBoards[_board]?.name ?? _board}',
        ),
        if (wires.isEmpty)
          Text(
            'No wires: it uses what is on the board.',
            style: OmniText.captionOf(context),
          ),
        for (final (i, w) in wires.indexed)
          OmniListRow(
            key: ValueKey('sample-wire-$i'),
            title: w.part,
            subtitle: 'to ${wirePlace(map, w)}',
            subtitleLines: 2,
            divider: i < wires.length - 1,
          ),
        const OmniSectionHeader('Libraries'),
        if (libraries.isEmpty)
          Text(
            'None beyond what comes with the board.',
            style: OmniText.captionOf(context),
          ),
        for (final l in libraries)
          OmniListRow(
            title: l.name,
            subtitle: 'Version ${l.version}',
            divider: false,
          ),
      ],
    );
  }
}

/// Where a wire goes, in the board's own words: "left pin 11 (IO27)",
/// "pin 36 (3V3)", or the pin name when the board has no drawing.
String wirePlace(BoardMap? map, SampleWire w) {
  if (map == null) {
    return w.gpio != null ? 'GPIO ${w.gpio}' : _powerWords(w.power);
  }
  if (w.gpio case final gpio?) {
    final at = map.pinForGpio(gpio);
    return at == null ? 'GPIO $gpio' : map.place(at);
  }
  final use = switch (w.power) {
    'gnd' => HeaderUse.ground,
    '3v3' => HeaderUse.threeVolt,
    _ => HeaderUse.fiveVolt,
  };
  final at = map.pins.where((p) => p.$2.kind == use).firstOrNull;
  return at == null ? _powerWords(w.power) : map.place(at);
}

String _powerWords(String? power) => switch (power) {
  'gnd' => 'GND',
  '3v3' => '3.3 V',
  _ => '5 V',
};

/// A sample's whole source, to read, copy or share.
class SampleCodePage extends ConsumerWidget {
  const SampleCodePage({super.key, required this.sample});

  final Sample sample;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final source = ref.watch(_sourceProvider(sample.asset));
    return ListPage.custom(
      title: '${sample.id}.ino',
      actions: [
        OmniIconAction(
          key: const ValueKey('code-copy'),
          icon: Symbols.content_copy_rounded,
          label: 'Copy the code',
          onPressed: source.value == null
              ? null
              : () => copyText(context, source.value!, 'The code'),
        ),
        OmniIconAction(
          key: const ValueKey('code-share'),
          icon: Symbols.share_rounded,
          label: 'Share the code',
          onPressed: source.value == null
              ? null
              : () => ref.read(shareTextProvider)(
                  source.value!,
                  '${sample.id}.ino',
                ),
        ),
      ],
      state: OmniLoad.of(source, error: 'The code did not load.'),
      body: (context, padding) => SingleChildScrollView(
        padding: padding,
        child: SelectableText(
          source.value ?? '',
          key: const ValueKey('code-text'),
          style: OmniText.bodySmall.copyWith(
            fontFamily: 'monospace',
            fontFamilyFallback: const ['Menlo', 'Consolas', 'Roboto Mono'],
          ),
        ),
      ),
    );
  }
}

final _sourceProvider = FutureProvider.family<String, String>(
  (ref, asset) => ref.read(sampleBundleProvider).loadString(asset),
);
