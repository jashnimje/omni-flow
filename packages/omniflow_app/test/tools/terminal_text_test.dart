import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:omniflow_app/tools/terminal/terminal_text.dart';

void main() {
  final at = DateTime(2026, 12, 3, 14, 3, 7, 120);

  group('lines from bytes', () {
    test('a line ends at a line feed, and its CR is not shown', () {
      final b = TerminalBuffer();
      final done = b.receive(utf8.encode('temp: 21.5\r\nhum'), at);
      expect(done.map((l) => l.text), ['temp: 21.5']);
      expect(b.partial!.text, 'hum');
      b.receive(utf8.encode('idity: 40\n'), at);
      expect(b.lines.map((l) => l.text), ['temp: 21.5', 'humidity: 40']);
      expect(b.partial, isNull);
    });

    test('a line split across many reads keeps its first time', () {
      final b = TerminalBuffer();
      b.receive([0x41], at);
      b.receive([0x42, 0x0A], at.add(const Duration(seconds: 1)));
      expect(b.lines.single.at, at);
      expect(b.lines.single.text, 'AB');
    });

    test('control bytes show as dots, and the hex is every byte', () {
      final b = TerminalBuffer()..receive([0x01, 0x48, 0x69, 0x0D, 0x0A], at);
      expect(b.lines.single.text, '·Hi');
      expect(b.lines.single.hex, '01 48 69 0D 0A');
    });

    test('the oldest lines go past the limit', () {
      final b = TerminalBuffer(maxLines: 3);
      for (var i = 0; i < 5; i++) {
        b.receive(utf8.encode('$i\n'), at);
      }
      expect(b.lines.map((l) => l.text), ['2', '3', '4']);
    });

    test('what was sent is kept, marked as sent', () {
      final b = TerminalBuffer()..sent(utf8.encode('led on\n'), at);
      expect(b.lines.single.sent, isTrue);
      expect(b.lines.single.text, 'led on');
    });
  });

  test('hex typed in any common form, and a bad one refused', () {
    expect(parseHex('48 65 6c'), [0x48, 0x65, 0x6C]);
    expect(parseHex('0x48,0x65'), [0x48, 0x65]);
    expect(parseHex('48650A'), [0x48, 0x65, 0x0A]);
    expect(parseHex('4'), isNull);
    expect(parseHex('zz'), isNull);
    expect(parseHex(''), isNull);
  });

  test('line endings are the bytes they say', () {
    expect(LineEnding.none.text, '');
    expect(LineEnding.lf.text, '\n');
    expect(LineEnding.cr.text, '\r');
    expect(LineEnding.crlf.text, '\r\n');
  });

  test('the shared log has the time and marks what was sent', () {
    final b = TerminalBuffer()
      ..sent(utf8.encode('status\n'), at)
      ..receive(utf8.encode('ok\n'), at);
    expect(terminalLog(b.all), '14:03:07.120 > status\n14:03:07.120   ok\n');
    expect(
      terminalLog(b.all, timestamps: false, hex: true),
      '> 73 74 61 74 75 73 0A\n  6F 6B 0A\n',
    );
  });

  group('the plotter reads', () {
    test('named values, one or several a line', () {
      expect(plotValues('temp: 21.5'), [(name: 'temp', value: 21.5)]);
      expect(plotValues('temp: 21.5 humidity: 40'), [
        (name: 'temp', value: 21.5),
        (name: 'humidity', value: 40.0),
      ]);
      expect(plotValues('a=1, b=-2.5'), [
        (name: 'a', value: 1.0),
        (name: 'b', value: -2.5),
      ]);
      expect(plotValues('distance cm: 12'), [
        (name: 'distance cm', value: 12.0),
      ]);
    });

    test('plain numbers, by their place on the line', () {
      expect(plotValues('21.5,40'), [
        (name: '1', value: 21.5),
        (name: '2', value: 40.0),
      ]);
      expect(plotValues('1 2\t3'), [
        (name: '1', value: 1.0),
        (name: '2', value: 2.0),
        (name: '3', value: 3.0),
      ]);
      expect(plotValues('1e3'), [(name: '1', value: 1000.0)]);
    });

    test('nothing from log text', () {
      expect(plotValues('Connecting to Wi-Fi'), isEmpty);
      expect(plotValues('ready 3 times'), isEmpty);
      expect(plotValues(''), isEmpty);
    });

    test('keeps the last points of each series and its range', () {
      final p = PlotData(maxPoints: 3);
      for (final l in ['t: 1', 'boot', 't: 2 h: 50', 't: 3', 't: 4']) {
        p.add(l);
      }
      expect(p.series['t'], [2.0, 3.0, 4.0]);
      expect(p.series['h'], [50.0]);
      expect(p.count, 4);
      expect(p.range, (2.0, 50.0));
      final flat = PlotData()..add('x: 5');
      expect(flat.range, (4.0, 6.0));
    });
  });
}
