import 'dart:convert';

import 'package:omniflow_engine/omniflow_engine.dart';
import 'package:test/test.dart';

/// The same cases as the app's plotter test, so the CLI plots a line as
/// the app does.
void main() {
  group('serialPlotValues', () {
    test('named values', () {
      expect(serialPlotValues('temp: 21.5'), [(name: 'temp', value: 21.5)]);
      expect(serialPlotValues('temp: 21.5 humidity: 40'), [
        (name: 'temp', value: 21.5),
        (name: 'humidity', value: 40.0),
      ]);
      expect(serialPlotValues('a=1, b=-2.5'), [
        (name: 'a', value: 1.0),
        (name: 'b', value: -2.5),
      ]);
      expect(serialPlotValues('distance cm: 12'), [
        (name: 'distance cm', value: 12.0),
      ]);
    });

    test('plain numbers, by their place on the line', () {
      expect(serialPlotValues('21.5,40'), [
        (name: '1', value: 21.5),
        (name: '2', value: 40.0),
      ]);
      expect(serialPlotValues('1 2\t3'), [
        (name: '1', value: 1.0),
        (name: '2', value: 2.0),
        (name: '3', value: 3.0),
      ]);
      expect(serialPlotValues('1e3'), [(name: '1', value: 1000.0)]);
    });

    test('nothing from log text', () {
      expect(serialPlotValues('Connecting to Wi-Fi'), isEmpty);
      expect(serialPlotValues('ready 3 times'), isEmpty);
      expect(serialPlotValues(''), isEmpty);
    });
  });

  test('lines end at a line feed, and the rest waits', () {
    final lines = SerialLines();
    expect(lines.add(utf8.encode('hel')), isEmpty);
    expect(lines.add(utf8.encode('lo\r\nwor')), ['hello']);
    expect(lines.add([0x6C, 0x07, 0x64, 0x0A]), ['worl·d']);
    expect(lines.add(utf8.encode('tail')), isEmpty);
    expect(lines.flush(), 'tail');
    expect(lines.flush(), isNull);
  });
}
