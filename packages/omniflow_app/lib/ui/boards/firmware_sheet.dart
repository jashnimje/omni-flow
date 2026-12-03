import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../api/screen_calls.dart';
import '../../service/pico_drive.dart';
import '../../state/providers.dart';
import '../design/design.dart';
import 'usb_board.dart';

/// The boards OmniFlow ships firmware for, with what each is called and
/// the asset the app carries.
const firmwareChips = {
  'esp32': (name: 'ESP32', asset: 'assets/firmware/esp32.bin'),
  'esp8266': (
    name: 'ESP8266 (NodeMCU, Wemos D1)',
    asset: 'assets/firmware/esp8266.bin',
  ),
  'uno': (name: 'Arduino Uno or Nano', asset: 'assets/firmware/uno.hex'),
  'pico_w': (name: 'Raspberry Pi Pico W', asset: picoFirmwareAsset),
};

/// Where writing a Pico W's program stands. It is written to the drive
/// the Pico shows while BOOTSEL is held, not over a serial port.
enum PicoStep {
  checking,
  ready,
  looking,
  notFound,
  picking,
  cancelled,
  notPico,
  writing,
  done,
  failed,
  damaged,
}

/// Writes firmware to a board plugged into the phone: OmniFlow's own, so
/// a blank board becomes one OmniFlow can use, or the user's own build.
/// Once a Pico W has its program, it goes straight on to the Wi-Fi and name
/// setup over USB: opened here, or, when [setUpAfter] is false because the
/// caller is that setup, by the caller on the true this returns.
Future<bool> showFirmwareSheet(
  BuildContext context, {
  bool setUpAfter = true,
}) async {
  final next = await SheetTemplate.show<bool>(
    context,
    builder: (_) => const _FirmwareSheet(),
  );
  if (next == true && setUpAfter && context.mounted) {
    await showUsbBoardSheet(context);
  }
  return next == true;
}

class _FirmwareSheet extends ConsumerStatefulWidget {
  const _FirmwareSheet();

  @override
  ConsumerState<_FirmwareSheet> createState() => _FirmwareSheetState();
}

class _FirmwareSheetState extends ConsumerState<_FirmwareSheet> {
  List<String>? _ports;
  String? _port;
  var _chip = 'esp32';

  /// Erase the whole chip first, so nothing of the old program or its
  /// saved settings stays. ESP boards only.
  var _erase = false;

  /// The user's own image, when they picked one.
  ({String name, String path})? _own;
  ({String stage, double done})? _progress;
  StreamSubscription<Map<String, Object?>>? _events;
  String? _result;
  String? _error;

  var _picoStep = PicoStep.checking;
  CheckedFirmware? _pico;
  String? _picoError;

  bool get _isPico => _chip == 'pico_w';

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
    final r = await ref.read(engineClientProvider).call(BoardCalls.ports);
    if (!mounted) return;
    final ports = [
      for (final p in (r['ports'] as List? ?? const []))
        if ('$p'.startsWith('usb:') || '$p'.startsWith('/dev/')) '$p',
    ];
    setState(() {
      _ports = ports;
      _port = ports.length == 1 ? ports.single : null;
    });
  }

  void _chooseChip(String chip) {
    setState(() {
      _chip = chip;
      _own = null;
    });
    if (chip == 'pico_w' && _pico == null) unawaited(_checkPico());
  }

  /// Reads the Pico W program the app carries and checks it against the
  /// checksum the release built it with.
  Future<void> _checkPico() async {
    setState(() => _picoStep = PicoStep.checking);
    final checked = await loadPicoFirmware(ref.read(firmwareBundleProvider));
    if (!mounted) return;
    setState(() {
      _pico = checked;
      _picoStep = checked.image == null ? PicoStep.damaged : PicoStep.ready;
    });
  }

  Future<void> _findDrive() async {
    setState(() {
      _picoStep = PicoStep.looking;
      _picoError = null;
    });
    final found = await ref.read(picoDriveProvider).find();
    if (!mounted) return;
    if (!found.found && found.drives == 0) {
      setState(() => _picoStep = PicoStep.notFound);
      return;
    }
    await _pickDrive();
  }

  Future<void> _pickDrive() async {
    final drive = ref.read(picoDriveProvider);
    setState(() {
      _picoStep = PicoStep.picking;
      _picoError = null;
    });
    try {
      final picked = await drive.pick();
      if (!mounted) return;
      if (picked == null) {
        setState(() => _picoStep = PicoStep.cancelled);
        return;
      }
      if (!picked.pico) {
        setState(() => _picoStep = PicoStep.notPico);
        return;
      }
      setState(() => _picoStep = PicoStep.writing);
      await drive.write(picked.uri, _pico!.image!);
      if (mounted) setState(() => _picoStep = PicoStep.done);
    } on PicoDriveException catch (e) {
      if (!mounted) return;
      setState(() {
        _picoStep = PicoStep.failed;
        _picoError = e.message;
      });
    }
  }

  /// Straight on to Wi-Fi and the name, over the USB the Pico is on.
  void _setUpPico() => Navigator.of(context).pop(true);

  Future<void> _pickOwn() async {
    final ext = _chip == 'uno' ? 'hex' : 'bin';
    final files = await ref.read(phoneFilesProvider).pick(extensions: [ext]);
    if (files.isEmpty || !mounted) return;
    setState(() => _own = files.first);
  }

  /// The image as a file the engine reads: the user's, or the app's asset
  /// copied out of the APK.
  Future<String> _imagePath() async {
    if (_own case final own?) return own.path;
    final asset = firmwareChips[_chip]!.asset;
    final data = await rootBundle.load(asset);
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/${asset.split('/').last}');
    await file.writeAsBytes(data.buffer.asUint8List(), flush: true);
    return file.path;
  }

  Future<void> _flash() async {
    final port = _port;
    if (port == null) return;
    final ok = await confirm(
      context,
      title: 'Write firmware to this board?',
      body:
          'It replaces what the board runs now, and its Wi-Fi and pins are '
          'set up again afterwards. Keep the cable in until it says done.',
      action: 'Write it',
      destructive: true,
    );
    if (!ok || !mounted) return;
    final engine = ref.read(engineClientProvider);
    setState(() {
      _error = null;
      _result = null;
      _progress = (stage: 'Starting', done: 0);
    });
    await _events?.cancel();
    _events = engine.events
        .where((e) => e['event'] == 'board.flashProgress' && e['port'] == port)
        .listen((e) {
          if (!mounted) return;
          setState(
            () => _progress = (
              stage: '${e['stage']}',
              done: (e['done'] as num? ?? 0).toDouble(),
            ),
          );
        });
    String file;
    try {
      file = await _imagePath();
    } on Object {
      if (!mounted) return;
      setState(() {
        _progress = null;
        _error = 'This copy of the app has no firmware for that board.';
      });
      return;
    }
    final r = await engine.call(BoardCalls.flash, {
      'port': port,
      // The user's own .bin for the ESP32 family goes to whichever of
      // ESP32, S2, S3, C3 or C6 is on the port. Its header names the chip
      // it was built for, and a mismatch is refused before anything is
      // written.
      'chip': _own != null && _chip == 'esp32' ? 'esp' : _chip,
      'file': file,
      if (_erase && _chip != 'uno') 'erase': true,
    });
    if (!mounted) return;
    setState(() {
      _progress = null;
      if (r['ok'] == true) {
        final seconds = ((r['ms'] as num? ?? 0) / 1000).round();
        _result = _own == null
            ? 'OmniFlow is on the board ($seconds s). Set it up next: give '
                  'it a name and your Wi-Fi.'
            : 'Your firmware is on the board ($seconds s).';
      } else {
        _error = errorMessage(r);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final ports = _ports;
    final progress = _progress;
    final hasPorts = ports != null && ports.isNotEmpty;
    final chips = [
      const OmniSectionHeader('Which board is it?'),
      Wrap(
        spacing: OmniSpace.sm,
        runSpacing: OmniSpace.sm,
        children: [
          for (final MapEntry(key: chip, value: c) in firmwareChips.entries)
            OmniFilterChip(
              key: ValueKey('fw-chip-$chip'),
              label: c.name,
              selected: _chip == chip,
              onTap: () => _chooseChip(chip),
            ),
        ],
      ),
      const SizedBox(height: OmniSpace.sm),
    ];
    if (_isPico) return _picoSheet(context, chips);
    return SheetTemplate(
      title: 'Put the OmniFlow program on a board',
      subtitle:
          'A board runs one small program, called firmware. Write '
          'OmniFlow\'s to a new board, or to put OmniFlow back on one.',
      state: OmniLoad.flags(loading: ports == null),
      primaryLabel: hasPorts
          ? (progress == null ? 'Write the program' : 'Writing…')
          : null,
      primaryKey: const ValueKey('fw-write'),
      onPrimary: progress != null || _port == null ? null : _flash,
      missing: progress == null ? 'Tap the board to write to first.' : null,
      banners: [
        if (_error case final e?)
          OmniBanner.error(key: const ValueKey('fw-error'), e),
        if (_result case final r?)
          OmniBanner.info(key: const ValueKey('fw-done'), r),
      ],
      children: (context) => [
        if (!hasPorts) ...[
          const OmniBanner.info(
            'Plug the board into this phone with a USB data cable, and say '
            'yes if the phone asks to let OmniFlow use it.',
            key: ValueKey('fw-none'),
          ),
          OmniButton.ghost(
            key: const ValueKey('fw-look-again'),
            label: 'Look again',
            icon: OmniIcons.retry,
            onPressed: _look,
          ),
          const SizedBox(height: OmniSpace.sm),
          OmniListRow(
            key: const ValueKey('fw-pico'),
            icon: OmniIcons.board,
            title: 'It is a Pico W',
            subtitle: 'Written to the drive it shows, not over a cable port',
            chevron: true,
            onTap: () => _chooseChip('pico_w'),
          ),
        ] else ...[
          for (final p in ports)
            OmniListRow(
              key: ValueKey('fw-port-$p'),
              icon: OmniIcons.board,
              title: ports.length == 1 ? 'The board on USB' : p,
              selected: p == _port,
              trailing: p == _port
                  ? Icon(OmniIcons.check, color: OmniPalette.of(context).accent)
                  : null,
              onTap: () => setState(() => _port = p),
            ),
          ...chips,
          OmniListRow(
            key: const ValueKey('fw-own'),
            icon: OmniIcons.edit,
            title: _own == null ? 'The OmniFlow program' : _own!.name,
            subtitle: _own == null
                ? 'Or tap to write your own ${_chip == 'uno' ? '.hex' : '.bin'}, built with the Arduino IDE or arduino-cli'
                : _chip == 'esp32'
                ? 'Your own program, for an ESP32, S2, S3, C3 or C6. Tap to '
                      'choose another'
                : 'Your own program. Tap to choose another',
            subtitleLines: 2,
            chevron: true,
            onTap: _pickOwn,
          ),
          if (_chip != 'uno')
            OmniListRow(
              key: const ValueKey('fw-erase'),
              icon: OmniIcons.delete,
              title: 'Erase the board first',
              subtitle:
                  'Wipes everything on it, saved Wi-Fi too. Slower, for a '
                  'board that misbehaves',
              subtitleLines: 2,
              trailing: Switch(
                value: _erase,
                onChanged: progress != null
                    ? null
                    : (v) => setState(() => _erase = v),
              ),
            ),
          if (progress case final p?) ...[
            const SizedBox(height: OmniSpace.md),
            Text(p.stage, key: const ValueKey('fw-stage')),
            const SizedBox(height: OmniSpace.xs),
            OmniProgressBar(
              key: const ValueKey('fw-progress'),
              value: p.stage == 'Writing' ? p.done : null,
              semanticLabel: p.stage,
            ),
          ],
        ],
      ],
    );
  }

  Widget _picoSheet(BuildContext context, List<Widget> chips) {
    final step = _picoStep;
    final busy = const {
      PicoStep.looking,
      PicoStep.picking,
      PicoStep.writing,
    }.contains(step);
    final kb = ((_pico?.bytes ?? 0) / 1024).round();
    return SheetTemplate(
      title: 'Put the OmniFlow program on a Pico W',
      subtitle:
          'The Pico W takes its program as a file, copied to the drive it '
          'shows while its BOOTSEL button is held.',
      state: OmniLoad.flags(loading: step == PicoStep.checking),
      primaryLabel: switch (step) {
        PicoStep.damaged => null,
        PicoStep.done => 'Set up Wi-Fi and name',
        PicoStep.writing => 'Writing…',
        PicoStep.looking || PicoStep.picking => 'Looking for the drive…',
        _ => 'Find the RPI-RP2 drive',
      },
      primaryKey: ValueKey(
        step == PicoStep.done ? 'fw-pico-next' : 'fw-pico-find',
      ),
      onPrimary: busy
          ? null
          : step == PicoStep.done
          ? _setUpPico
          : _findDrive,
      secondaryLabel: step == PicoStep.notFound ? 'Choose it myself' : null,
      onSecondary: step == PicoStep.notFound ? _pickDrive : null,
      banners: [
        if (step == PicoStep.damaged)
          OmniBanner.error(
            key: const ValueKey('fw-pico-damaged'),
            _pico?.error ??
                'This copy of the app has no firmware for the Pico W.',
          ),
        if (step == PicoStep.notFound)
          const OmniBanner.warning(
            key: ValueKey('fw-pico-not-found'),
            'No drive is plugged in. Hold BOOTSEL on the Pico W, plug it in '
            'through the USB adapter, then let go. A drive called RPI-RP2 '
            'shows up.',
          ),
        if (step == PicoStep.cancelled)
          const OmniBanner.info(
            key: ValueKey('fw-pico-cancelled'),
            'The picker closed without a drive, so nothing was written. Tap '
            'Find the RPI-RP2 drive to try again.',
          ),
        if (step == PicoStep.notPico)
          const OmniBanner.warning(
            key: ValueKey('fw-pico-wrong-drive'),
            'That is not the Pico\'s drive, so nothing was written. Pick the '
            'drive called RPI-RP2.',
          ),
        if (step == PicoStep.failed)
          OmniBanner.error(
            key: const ValueKey('fw-pico-failed'),
            '${_picoError ?? 'The program could not be written.'} Keep the '
            'Pico W plugged in, hold BOOTSEL again if its drive went away, and '
            'try again.',
          ),
        if (step == PicoStep.done)
          const OmniBanner.info(
            key: ValueKey('fw-pico-done'),
            'OmniFlow is on the Pico W. It restarts by itself in a few '
            'seconds. Keep it plugged in to give it your Wi-Fi and a name.',
          ),
      ],
      children: (context) => [
        ...chips,
        for (final (i, line) in const [
          'Hold the BOOTSEL button on the Pico W.',
          'Plug it into this phone through a USB OTG adapter, then let go.',
          'Tap Find the RPI-RP2 drive, then pick that drive.',
        ].indexed)
          OmniListRow(
            key: ValueKey('fw-pico-step-$i'),
            leading: CircleAvatar(
              radius: 16,
              backgroundColor: OmniPalette.of(context).accentSoft,
              child: Text(
                '${i + 1}',
                style: OmniText.label.copyWith(
                  color: OmniPalette.of(context).onAccentSoft,
                ),
              ),
            ),
            title: line,
            subtitleLines: 2,
            divider: i < 2,
          ),
        if (_pico?.image != null)
          Text(
            'The program is checked: $kb KB, the same as the release built.',
            key: const ValueKey('fw-pico-checked'),
            style: OmniText.captionOf(context),
          ),
        if (step == PicoStep.writing) ...[
          const SizedBox(height: OmniSpace.md),
          const OmniProgressBar(
            key: ValueKey('fw-pico-progress'),
            semanticLabel: 'Writing',
          ),
        ],
      ],
    );
  }
}
