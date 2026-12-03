import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omniflow_app/service/arduino_cli.dart';
import 'package:omniflow_app/service/bluetooth_links.dart';
import 'package:omniflow_app/service/usb_links.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const bt = MethodChannel('omniflow/bt');
  const btData = EventChannel('omniflow/bt_data');
  const usb = MethodChannel('omniflow/usb');

  late List<MethodCall> calls;
  late StreamController<Object?> sink;

  setUp(() {
    calls = [];
    sink = StreamController<Object?>.broadcast();
    messenger.setMockMethodCallHandler(bt, (call) async {
      calls.add(call);
      return call.method == 'ports'
          ? [
              {
                'path': 'bt:98:D3:31:F5:2A:10',
                'kind': 'bluetooth',
                'name': 'HC-05',
              },
            ]
          : null;
    });
    messenger.setMockStreamHandler(
      btData,
      MockStreamHandler.inline(
        onListen: (_, out) => sink.stream.listen(out.success),
      ),
    );
    messenger.setMockMethodCallHandler(usb, (call) async {
      calls.add(call);
      return switch (call.method) {
        'ports' => [
          {
            'path': 'usb:1a86:7523',
            'name': 'USB serial',
            'maker': 'QinHeng',
            'allowed': true,
          },
        ],
        'permission' => true,
        _ => null,
      };
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(bt, null);
    messenger.setMockMethodCallHandler(usb, null);
    messenger.setMockStreamHandler(btData, null);
  });

  test(
    'the phone lists USB and paired Bluetooth boards, but finds on USB only',
    () async {
      final links = PhoneSerialLinks(UsbLinks(), BluetoothLinks());
      expect(await links.ports(), ['usb:1a86:7523']);
      final described = await links.describePorts();
      expect(described.map((p) => p['kind']), ['usb', 'bluetooth']);
      expect(described.first['maker'], 'QinHeng');
      expect(described.last['name'], 'HC-05');
    },
  );

  test('a Bluetooth board opens, carries bytes both ways and closes', () async {
    final links = PhoneSerialLinks(UsbLinks(), BluetoothLinks());
    final link = await links.open('bt:98:D3:31:F5:2A:10', 9600);
    expect(calls.last.method, 'open');
    expect(calls.last.arguments, {'path': 'bt:98:D3:31:F5:2A:10'});
    final got = <int>[];
    link.input.listen(got.addAll);
    await pumpEventQueue();
    sink.add({
      'event': 'data',
      'path': 'bt:98:D3:31:F5:2A:10',
      'bytes': Uint8List.fromList([104, 105]),
    });
    await pumpEventQueue();
    expect(got, [104, 105]);
    await link.write([1, 2]);
    expect(calls.last.method, 'write');
    // A Bluetooth link has no reset lines: asking is a quiet no-op.
    await link.setLines(dtr: true, rts: true);
    expect(calls.last.method, 'write');
    await link.close();
    expect(calls.last.method, 'close');
  });

  test('a board that goes out of range ends its stream', () async {
    final link = await BluetoothLinks().open('bt:1', 9600);
    final done = Completer<void>();
    link.input.listen(null, onDone: done.complete);
    await pumpEventQueue();
    sink.add({'event': 'closed', 'path': 'bt:1'});
    await done.future.timeout(const Duration(seconds: 1));
  });

  test('a board that will not connect says so plainly', () async {
    messenger.setMockMethodCallHandler(bt, (call) async {
      throw PlatformException(
        code: 'device_error',
        message: 'Bluetooth is off',
      );
    });
    await expectLater(
      BluetoothLinks().open('bt:1', 9600),
      throwsA(predicate((e) => '$e'.contains('Bluetooth is off'))),
    );
  });

  group('arduino-cli', () {
    test(
      'installs the libraries, then builds and uploads in one call',
      () async {
        final runs = <List<String>>[];
        final cli = ArduinoCli(
          run: (exe, args) async {
            runs.add(args);
            return ProcessResult(1, 0, 'Sketch uses 1000 bytes\nDone', '');
          },
        );
        if (await cli.find() == null) {
          markTestSkipped('no arduino-cli on this computer');
          return;
        }
        final out = await cli.buildAndUpload(
          id: 'blink',
          source: 'void setup() {}\nvoid loop() {}\n',
          fqbn: 'esp32:esp32:esp32',
          port: '/dev/cu.usbserial-1',
          libraries: ['OneWire@2.3.8'],
        );
        expect(runs.first, ['lib', 'install', 'OneWire@2.3.8']);
        expect(runs.last.sublist(0, 6), [
          'compile',
          '--upload',
          '--fqbn',
          'esp32:esp32:esp32',
          '--port',
          '/dev/cu.usbserial-1',
        ]);
        expect(runs.last.last, endsWith('/blink'));
        expect(out, contains('Done'));
      },
    );

    test('a failed build says what failed and keeps the output', () async {
      final cli = ArduinoCli(
        run: (exe, args) async =>
            ProcessResult(1, 1, '', 'Error: platform not installed'),
      );
      if (await cli.find() == null) {
        markTestSkipped('no arduino-cli on this computer');
        return;
      }
      await expectLater(
        cli.buildAndUpload(
          id: 'blink',
          source: '',
          fqbn: 'esp32:esp32:esp32',
          port: '/dev/x',
          libraries: const [],
        ),
        throwsA(
          isA<SketchBuildFailure>()
              .having((e) => e.message, 'message', contains('core installed'))
              .having(
                (e) => e.output,
                'output',
                contains('platform not installed'),
              ),
        ),
      );
    });
  });
}
