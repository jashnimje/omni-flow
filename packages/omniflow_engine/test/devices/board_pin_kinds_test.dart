import 'package:omniflow_engine/omniflow_engine.dart';
import 'package:test/test.dart';

Map<String, String> _labels(BoardPin pin) => {
  for (final e in pin.events) e.id: e.label,
};

void main() {
  group('a pin kind', () {
    test('a motion sensor reads motion seen and stopped', () {
      final pins = parseBoardPins({
        'motion': {'pin': 15, 'mode': 'in', 'kind': 'motion'},
        'hall': {'pin': 14, 'mode': 'in', 'kind': 'motion'},
      });
      expect(_labels(pins[0]), {
        'motion.changed': 'motion changed',
        'motion.pressed': 'motion seen',
        'motion.released': 'motion stopped',
      });
      expect(_labels(pins[1])['hall.pressed'], 'hall motion seen');
      expect(pins[0].invert, isFalse, reason: 'a PIR is on when HIGH');
      expect(pins[0].toJson(), {
        'pin': 15,
        'mode': 'in',
        'watch': {'ms': 50, 'delta': 0},
        'kind': 'motion',
      });
    });

    test('a door contact reads closed and opened', () {
      final door = parseBoardPins({
        'front_door': {'pin': 4, 'mode': 'in_pullup', 'kind': 'contact'},
      }).single;
      expect(_labels(door)['front_door.pressed'], 'front door closed');
      expect(_labels(door)['front_door.released'], 'front door opened');
      expect(door.invert, isTrue, reason: 'pull-up and active low');
    });

    test('a pin with no kind keeps the words and keys it always had', () {
      final button = parseBoardPins({
        'door_sensor': {'pin': 3, 'mode': 'in_pullup'},
      }).single;
      expect(_labels(button), {
        'door_sensor.changed': 'door_sensor changed',
        'door_sensor.pressed': 'door_sensor pressed',
        'door_sensor.released': 'door_sensor released',
      });
      expect(button.kind, isNull);
      expect(button.toJson().containsKey('kind'), isFalse);
    });

    test('an unknown kind is refused at its path', () {
      expect(
        () => parseBoardPins({
          'x': {'pin': 2, 'mode': 'out', 'kind': 'laser'},
        }),
        throwsA(
          isA<ValidationException>().having(
            (e) => e.issues.single.path,
            'path',
            r'$.x.kind',
          ),
        ),
      );
    });

    test('the kind does not change the capability a rule names', () {
      final relay = parseBoardPins({
        'lamp': {'pin': 2, 'mode': 'out', 'invert': true, 'kind': 'relay'},
      }).single;
      expect(relay.capability.id, 'lamp');
      expect(relay.capability.type, CapabilityType.toggle);
      expect(relay.toJson(), {
        'pin': 2,
        'mode': 'out',
        'invert': true,
        'kind': 'relay',
      });
    });
  });
}
