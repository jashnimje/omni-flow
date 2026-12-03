import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../api/screen_calls.dart';
import '../../service/app_update.dart' show UpdateFailure;
import '../../service/arduino_cli.dart';
import '../../service/pico_drive.dart';
import '../../state/providers.dart';
import '../../tools/samples/sample_index.dart';
import '../boards/firmware_sheet.dart';
import '../design/design.dart';
import 'tool_providers.dart';

/// Puts [sample] on a [board]: the release's ready-built image over USB
/// (or the Pico's drive), or, on a computer with arduino-cli, built from
/// the source and written in one step. Says first that it replaces
/// OmniFlow's own program, and offers to put that back after.
Future<void> showSampleFlashSheet(
  BuildContext context, {
  required Sample sample,
  required String board,
}) async {
  final putBack = await SheetTemplate.show<bool>(
    context,
    builder: (_) => SampleFlashSheet(sample: sample, board: board),
  );
  if (putBack == true && context.mounted) await showFirmwareSheet(context);
}

enum _Step { choosing, downloading, writing, done, failed }

class SampleFlashSheet extends ConsumerStatefulWidget {
  const SampleFlashSheet({
    super.key,
    required this.sample,
    required this.board,
  });

  final Sample sample;
  final String board;

  @override
  ConsumerState<SampleFlashSheet> createState() => _SampleFlashSheetState();
}

class _SampleFlashSheetState extends ConsumerState<SampleFlashSheet> {
  List<String>? _ports;
  String? _port;
  String? _cli;
  var _useCli = true;
  var _step = _Step.choosing;
  double? _progress;
  String _stage = '';
  String? _error;
  String? _detail;
  StreamSubscription<Map<String, Object?>>? _events;

  Sample get _s => widget.sample;
  bool get _pico => widget.board == 'pico_w';
  bool get _computer => ref.read(flashRouteProvider) == FlashRoute.computer;
  String get _boardName => sampleBoards[widget.board]?.name ?? widget.board;

  @override
  void initState() {
    super.initState();
    _look();
  }

  @override
  void dispose() {
    _events?.cancel();
    super.dispose();
  }

  Future<void> _look() async {
    setState(() => _ports = null);
    final cli = _computer ? await ref.read(sketchBuilderProvider).find() : null;
    final r = await ref.read(engineClientProvider).call(BoardCalls.ports);
    if (!mounted) return;
    final ports = [for (final p in (r['ports'] as List? ?? const [])) '$p'];
    setState(() {
      _cli = cli;
      _ports = ports;
      _port = ports.length == 1 ? ports.single : _port;
    });
  }

  /// A Pico on a phone is written through its drive, so it needs no port.
  bool get _needsPort => !(_pico && !(_cli != null && _useCli));

  Future<void> _flash() async {
    final ok = await confirm(
      context,
      title: 'Put "${_s.title}" on the board?',
      body:
          'It replaces what the board runs now, OmniFlow\'s program too. '
          'Until OmniFlow is put back, the board does not answer OmniFlow. '
          'Keep the cable in until it says done.',
      action: 'Install on board',
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() {
      _error = null;
      _detail = null;
    });
    try {
      if (_computer && _cli != null && _useCli) {
        await _build();
      } else if (_pico && !_computer) {
        await _picoDrive(await _image());
      } else if (_pico) {
        await _savePico(await _image());
      } else {
        await _write(await _image());
      }
      if (mounted) setState(() => _step = _Step.done);
    } on UpdateFailure catch (e) {
      _fail(e.message);
    } on SketchBuildFailure catch (e) {
      _fail(e.message, e.output);
    } on PicoDriveException catch (e) {
      _fail(e.message);
    } on _Failed catch (e) {
      _fail(e.message);
    }
  }

  void _fail(String message, [String? detail]) {
    if (!mounted) return;
    setState(() {
      _step = _Step.failed;
      _error = message;
      _detail = detail;
      _progress = null;
    });
  }

  Future<List<int>> _image() async {
    setState(() {
      _step = _Step.downloading;
      _stage = 'Getting the ready-built program';
      _progress = null;
    });
    return ref
        .read(sampleImagesProvider)
        .image(
          _s.imageName(widget.board),
          onProgress: (p) {
            if (mounted) setState(() => _progress = p);
          },
        );
  }

  Future<void> _build() async {
    setState(() {
      _step = _Step.writing;
      _stage = 'Building and writing with arduino-cli';
      _progress = null;
    });
    final source = await ref.read(sampleBundleProvider).loadString(_s.asset);
    final out = await ref
        .read(sketchBuilderProvider)
        .buildAndUpload(
          id: _s.id,
          source: source,
          fqbn: _s.fqbn(widget.board),
          port: _port!,
          libraries: [for (final l in _s.librariesFor(widget.board)) l.spec],
        );
    if (mounted) setState(() => _detail = out);
  }

  Future<void> _write(List<int> image) async {
    final dir = await ref.read(sampleTempDirProvider)();
    final file = File(
      '${dir.path}/sample-${_s.id}-${widget.board}.'
      '${sampleBoards[widget.board]!.ext}',
    )..writeAsBytesSync(image, flush: true);
    if (!mounted) return;
    final engine = ref.read(engineClientProvider);
    setState(() {
      _step = _Step.writing;
      _stage = 'Connecting';
      _progress = null;
    });
    await _events?.cancel();
    _events = engine.events
        .where((e) => e['event'] == 'board.flashProgress' && e['port'] == _port)
        .listen((e) {
          if (!mounted) return;
          setState(() {
            _stage = '${e['stage']}';
            _progress = e['stage'] == 'Writing'
                ? (e['done'] as num? ?? 0).toDouble()
                : null;
          });
        });
    final r = await engine.call(BoardCalls.flash, {
      'port': _port,
      'chip': widget.board == 'uno' ? 'uno' : widget.board,
      'file': file.path,
    });
    if (r['ok'] != true) throw _Failed(errorMessage(r));
  }

  Future<void> _picoDrive(List<int> image) async {
    final drive = ref.read(picoDriveProvider);
    setState(() {
      _step = _Step.writing;
      _stage = 'Pick the RPI-RP2 drive';
    });
    final picked = await drive.pick();
    if (picked == null) {
      throw const _Failed(
        'No drive was picked, so nothing was written. Hold BOOTSEL as you '
        'plug the Pico W in, then try again.',
      );
    }
    if (!picked.pico) {
      throw const _Failed('That is not the Pico\'s drive. Pick RPI-RP2.');
    }
    setState(() => _stage = 'Writing');
    await drive.write(picked.uri, Uint8List.fromList(image));
  }

  /// A computer with no arduino-cli: the file goes to Downloads, to copy
  /// onto the Pico's drive.
  Future<void> _savePico(List<int> image) async {
    final dir = await getDownloadsDirectory() ?? await getTemporaryDirectory();
    final file = File('${dir.path}/${_s.id}-pico_w.uf2');
    await file.writeAsBytes(image, flush: true);
    if (mounted) {
      setState(
        () => _detail =
            'Saved as ${file.path}. Hold BOOTSEL as you plug the Pico W in, '
            'then copy the file onto the RPI-RP2 drive.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final ports = _ports;
    final busy = _step == _Step.downloading || _step == _Step.writing;
    final done = _step == _Step.done;
    return SheetTemplate(
      title: done ? 'It is on the board' : 'Install ${_s.title}',
      subtitle: 'To the $_boardName',
      state: OmniLoad.flags(loading: ports == null),
      primaryLabel: done
          ? 'Put OmniFlow back'
          : busy
          ? 'Working…'
          : 'Install on board',
      primaryKey: ValueKey(done ? 'sample-put-back' : 'sample-flash-go'),
      onPrimary: done
          ? () => Navigator.of(context).pop(true)
          : busy || (_needsPort && _port == null)
          ? null
          : _flash,
      secondaryLabel: done ? 'Keep the sample' : null,
      onSecondary: done ? () => Navigator.of(context).pop(false) : null,
      missing: _needsPort && _port == null && !busy
          ? 'Plug the board in and pick its port first.'
          : null,
      banners: [
        if (!done)
          const OmniBanner.warning(
            'Installing a sample replaces OmniFlow\'s program on that board. '
            'Afterwards, Put OmniFlow back writes it again, and the board '
            'keeps its place in your home.',
            key: ValueKey('sample-replaces'),
          ),
        if (done)
          OmniBanner.info(
            _pico && !_computer
                ? 'The Pico W restarts and runs the sample. Open the serial '
                      'terminal at 115200 to see what it prints.'
                : 'The board restarts and runs the sample. Open the serial '
                      'terminal at 115200 to see what it prints.',
            key: const ValueKey('sample-done'),
          ),
        if (_error case final e?)
          OmniBanner.error(e, key: const ValueKey('sample-error')),
      ],
      children: (context) => [
        if (_needsPort) ...[
          const OmniSectionHeader('Which port?'),
          if (ports != null && ports.isEmpty) ...[
            Text(
              'No board found on USB. Plug it in with a data cable and look '
              'again.',
              style: OmniText.captionOf(context),
            ),
            OmniButton.ghost(
              key: const ValueKey('sample-look-again'),
              label: 'Look again',
              icon: OmniIcons.retry,
              onPressed: _look,
            ),
          ],
          for (final p in ports ?? const <String>[])
            OmniListRow(
              key: ValueKey('sample-port-$p'),
              icon: OmniIcons.board,
              title: p.startsWith('usb:') && ports!.length == 1
                  ? 'The board on USB'
                  : p.split('/').last,
              trailing: p == _port
                  ? Icon(OmniIcons.check, color: OmniPalette.of(context).accent)
                  : null,
              onTap: busy ? null : () => setState(() => _port = p),
            ),
        ] else if (!done)
          Text(
            'Hold BOOTSEL on the Pico W while you plug it in, then let go. It '
            'shows a drive called RPI-RP2, which you pick next.',
            style: OmniText.captionOf(context),
          ),
        if (_computer && !done) ...[
          const SizedBox(height: OmniSpace.sm),
          OmniListRow(
            key: const ValueKey('sample-use-cli'),
            title: _cli == null
                ? 'Uses the ready-built copy'
                : 'Build it here with arduino-cli',
            subtitle: _cli == null
                ? 'Install arduino-cli to build it from the code instead'
                : 'Uses your own changes to the code. Off: the ready-built copy',
            subtitleLines: 2,
            trailing: _cli == null
                ? null
                : Switch(
                    value: _useCli,
                    onChanged: busy ? null : (v) => setState(() => _useCli = v),
                  ),
          ),
        ],
        if (busy) ...[
          const SizedBox(height: OmniSpace.md),
          Text(_stage, key: const ValueKey('sample-stage')),
          const SizedBox(height: OmniSpace.xs),
          OmniProgressBar(
            key: const ValueKey('sample-progress'),
            value: _progress,
            semanticLabel: _stage,
          ),
        ],
        if (_detail case final d?)
          OmniDisclosure(
            icon: OmniIcons.developer,
            title: 'Developer details',
            summary: 'What the tools said',
            children: [SelectableText(d, style: OmniText.bodySmall)],
          ),
      ],
    );
  }
}

class _Failed implements Exception {
  const _Failed(this.message);

  final String message;
}
