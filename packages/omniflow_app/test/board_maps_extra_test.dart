import 'package:flutter_test/flutter_test.dart';
import 'package:omniflow_app/ui/boards/board_maps.dart';

/// Each new map with its header lengths on the real board and whether the
/// board has a 5 V pin.
final boards = <(BoardMap, int, int, bool)>[
  (esp32C3DevKitM1, 15, 15, true),
  (d1Mini, 8, 8, true),
  (arduinoNano, 15, 15, true),
  (pico2W, 20, 20, true),
];

HeaderPin pinAt(List<HeaderPin> row, int number) =>
    row.singleWhere((p) => p.number == number);

void main() {
  for (final (map, leftCount, rightCount, has5v) in boards) {
    group(map.id, () {
      test('the headers have as many pins as the board', () {
        expect(map.left.where((p) => !p.isGap), hasLength(leftCount));
        expect(map.right.where((p) => !p.isGap), hasLength(rightCount));
      });

      test('no GPIO is on the headers twice', () {
        expect(map.gpios.toSet(), hasLength(map.gpios.length));
      });

      test('every suggested GPIO is on the headers and not avoided', () {
        final suggested = {...map.digital, ...map.analog, ...?map.servo};
        for (final gpio in suggested) {
          expect(map.gpios, contains(gpio), reason: 'GPIO $gpio');
          expect(map.avoid, isNot(contains(gpio)), reason: 'GPIO $gpio');
        }
        expect(map.digital.toSet(), hasLength(map.digital.length));
        expect(map.analog.toSet(), hasLength(map.analog.length));
      });

      test('it has ground, 3V3 and 5V pins', () {
        final kinds = {for (final (_, p) in map.pins) p.kind};
        expect(kinds, contains(HeaderUse.ground));
        expect(kinds, contains(HeaderUse.threeVolt));
        if (has5v) expect(kinds, contains(HeaderUse.fiveVolt));
      });
    });
  }

  test('ESP32-C3 DevKitM-1 pins match the J1 and J3 tables', () {
    final m = esp32C3DevKitM1;
    expect(pinAt(m.left, 4).gpio, 2);
    expect(pinAt(m.left, 9).gpio, 0);
    expect(pinAt(m.left, 11).gpio, 10);
    expect(pinAt(m.left, 13).kind, HeaderUse.fiveVolt);
    expect(pinAt(m.right, 2).gpio, 21);
    expect(pinAt(m.right, 3).gpio, 20);
    expect(pinAt(m.right, 6).gpio, 8);
    expect(pinAt(m.right, 11).gpio, 4);
    expect(pinAt(m.right, 14).gpio, 19);
    expect(m.analog.every((g) => g <= 4), isTrue);
    expect(m.place(m.pinForGpio(4)!), 'right pin 11 (IO4)');
  });

  test('D1 mini pins match the LOLIN pin table', () {
    final m = d1Mini;
    expect(pinAt(m.left, 2).label, 'A0');
    expect(pinAt(m.left, 2).gpio, 17);
    expect(pinAt(m.left, 4).gpio, 14);
    expect(pinAt(m.left, 7).gpio, 15);
    expect(pinAt(m.right, 3).gpio, 5);
    expect(pinAt(m.right, 6).gpio, 2);
    expect(pinAt(m.right, 8).kind, HeaderUse.fiveVolt);
    expect(m.avoid, containsAll([0, 1, 2, 3, 15]));
  });

  test('Nano pins match the A000005 pinout', () {
    final m = arduinoNano;
    expect(pinAt(m.left, 1).gpio, 13);
    expect(pinAt(m.left, 4).label, 'A0');
    expect(pinAt(m.left, 4).gpio, 14);
    expect(pinAt(m.left, 10).label, 'A6');
    expect(pinAt(m.left, 10).gpio, 20);
    expect(pinAt(m.left, 11).gpio, 21);
    expect(pinAt(m.right, 1).gpio, 12);
    expect(pinAt(m.right, 14).gpio, 0);
    expect(pinAt(m.right, 15).gpio, 1);
    expect(m.digital, isNot(contains(20)));
    expect(m.digital, isNot(contains(21)));
    expect(m.servo, isNot(contains(9)));
    expect(m.servo, isNot(contains(10)));
  });

  test('Pico 2 W pins match the Pico 2 W pinout', () {
    final m = pico2W;
    expect(pinAt(m.left, 1).gpio, 0);
    expect(pinAt(m.left, 20).gpio, 15);
    expect(pinAt(m.right, 31).gpio, 26);
    expect(pinAt(m.right, 34).gpio, 28);
    expect(pinAt(m.right, 36).kind, HeaderUse.threeVolt);
    expect(pinAt(m.right, 40).kind, HeaderUse.fiveVolt);
    for (final radio in [23, 24, 25, 29]) {
      expect(m.gpios, isNot(contains(radio)));
    }
    expect(m.place(m.pinForGpio(15)!), 'pin 20 (GP15)');
  });
}
