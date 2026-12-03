import 'package:flutter_test/flutter_test.dart';
import 'package:omniflow_app/tools/calc/calc.dart';

ResistorReading _read(List<BandColour> bands) => readBands(bands).value!;

ResistorBands _bands(double ohms, int count, [BandColour? tolerance]) =>
    bandsFor(ohms, count: count, tolerance: tolerance).value!;

void main() {
  group('formatting and parsing', () {
    test('resistances read with the usual prefixes', () {
      expect(formatOhms(4700), '4.7 kΩ');
      expect(formatOhms(220), '220 Ω');
      expect(formatOhms(1e6), '1 MΩ');
      expect(formatOhms(0.47), '0.47 Ω');
      expect(formatOhms(4990), '4.99 kΩ');
      expect(formatOhms(999.6), '1 kΩ');
      expect(formatOhms(26363.6), '26.4 kΩ');
    });

    test('other units take prefixes down to pico', () {
      expect(formatSi(0.02, 'A'), '20 mA');
      expect(formatSi(100e-9, 'F'), '100 nF');
      expect(formatSi(2.2e-6, 'F'), '2.2 µF');
      expect(formatSi(1.44, 'W'), '1.44 W');
      expect(formatSi(0, 'V'), '0 V');
    });

    test('values read with a prefix either side of the point', () {
      expect(parseOhms('4k7'), 4700);
      expect(parseOhms('4.7k'), 4700);
      expect(parseOhms('220R'), 220);
      expect(parseOhms('4R7'), 4.7);
      expect(parseOhms('R47'), 0.47);
      expect(parseOhms('1M'), 1e6);
      expect(parseOhms('10 kΩ'), 10000);
      expect(parseOhms('10000'), 10000);
      expect(parseOhms('abc'), isNull);
      expect(parseOhms('4.7k7'), isNull);
      expect(parseNumber('3,3'), 3.3);
      expect(parseNumber(''), isNull);
    });

    test('E12 and E24 picks', () {
      expect(ESeries.e12.atOrAbove(150), 150);
      expect(ESeries.e12.atOrAbove(200), 220);
      expect(ESeries.e12.atOrAbove(4710), 5600);
      expect(ESeries.e12.atOrAbove(8300), 10000);
      expect(ESeries.e12.atOrAbove(1000), 1000);
      expect(ESeries.e12.nearest(26363.6), 27000);
      expect(ESeries.e24.nearest(14000), 15000);
      expect(ESeries.e24.nearest(4.3), 4.3);
    });
  });

  group('resistor colour bands', () {
    test('brown black red gold is 1 kΩ ±5%', () {
      final r = _read(const [
        BandColour.brown,
        BandColour.black,
        BandColour.red,
        BandColour.gold,
      ]);
      expect(r.ohms, 1000);
      expect(r.value, '1 kΩ');
      expect(r.tolerance, 5);
      expect(r.detail, '±5%');
    });

    test('yellow violet black brown brown is 4.7 kΩ ±1%', () {
      final r = _read(const [
        BandColour.yellow,
        BandColour.violet,
        BandColour.black,
        BandColour.brown,
        BandColour.brown,
      ]);
      expect(r.value, '4.7 kΩ');
      expect(r.tolerance, 1);
      expect(r.tempco, isNull);
    });

    test('a sixth band gives the temperature drift', () {
      final r = _read(const [
        BandColour.brown,
        BandColour.black,
        BandColour.black,
        BandColour.brown,
        BandColour.brown,
        BandColour.red,
      ]);
      expect(r.value, '1 kΩ');
      expect(r.tempco, 50);
      expect(r.detail, '±1%, 50 ppm/K');
      expect(
        _read(const [
          BandColour.red,
          BandColour.red,
          BandColour.black,
          BandColour.black,
          BandColour.brown,
          BandColour.brown,
        ]).detail,
        '±1%, 100 ppm/K',
      );
    });

    test('gold and silver multipliers give fractions of an ohm', () {
      expect(
        _read(const [
          BandColour.orange,
          BandColour.orange,
          BandColour.silver,
          BandColour.gold,
        ]).value,
        '0.33 Ω',
      );
      expect(
        _read(const [
          BandColour.yellow,
          BandColour.violet,
          BandColour.gold,
          BandColour.none,
        ]).ohms,
        closeTo(4.7, 1e-12),
      );
    });

    test('a colour in a band it cannot be is a plain problem', () {
      final r = readBands(const [
        BandColour.gold,
        BandColour.black,
        BandColour.red,
        BandColour.gold,
      ]);
      expect(r.problem, 'Gold cannot be band 1 of 4');
    });

    test('each band offers only the colours it can be', () {
      expect(BandColour.forRole(BandRole.digit), hasLength(10));
      expect(BandColour.forRole(BandRole.multiplier), hasLength(12));
      expect(BandColour.forRole(BandRole.tempco), hasLength(9));
      expect(BandColour.forRole(BandRole.tolerance), contains(BandColour.none));
      expect(BandColour.red.meaning(BandRole.multiplier), '×100');
      expect(BandColour.silver.meaning(BandRole.multiplier), '×0.01');
      expect(BandColour.green.meaning(BandRole.multiplier), '×100k');
      expect(BandColour.blue.meaning(BandRole.tolerance), '±0.25%');
    });
  });

  group('value to bands', () {
    test('4.7 kΩ as 4 and 5 bands', () {
      final four = _bands(4700, 4);
      expect(four.bands, const [
        BandColour.yellow,
        BandColour.violet,
        BandColour.red,
        BandColour.gold,
      ]);
      expect(four.names, 'Yellow, violet, red, gold');
      expect(four.exact, isTrue);
      expect(_bands(4700, 5).bands, const [
        BandColour.yellow,
        BandColour.violet,
        BandColour.black,
        BandColour.brown,
        BandColour.brown,
      ]);
    });

    test('other values round trip through the bands', () {
      expect(_bands(220, 4).bands.take(3), const [
        BandColour.red,
        BandColour.red,
        BandColour.brown,
      ]);
      expect(_bands(1e6, 4).bands.take(3), const [
        BandColour.brown,
        BandColour.black,
        BandColour.green,
      ]);
      expect(_bands(0.47, 4).bands[2], BandColour.silver);
      for (final ohms in [1.0, 10.0, 33.0, 470.0, 1500.0, 68000.0, 2.2e6]) {
        expect(readBands(_bands(ohms, 4).bands).value!.ohms, ohms);
        expect(readBands(_bands(ohms, 5).bands).value!.ohms, ohms);
      }
    });

    test('a value with more digits than the bands is rounded', () {
      final r = _bands(4750, 4);
      expect(r.exact, isFalse);
      expect(r.ohms, 4800);
      expect(_bands(4750, 5).exact, isTrue);
      expect(_bands(999.6, 4).ohms, 1000);
    });

    test('the tolerance band is the one asked for', () {
      expect(_bands(4700, 4, BandColour.silver).bands.last, BandColour.silver);
      expect(_bands(4700, 5).bands.last, BandColour.brown);
    });

    test('values out of reach say so', () {
      expect(bandsFor(null, count: 4).missing, 'Enter the resistance');
      expect(bandsFor(0, count: 4).problem, 'Enter a resistance above zero');
      expect(
        bandsFor(0.05, count: 4).problem,
        'Too small for colour bands. The least is 0.1 Ω',
      );
      expect(bandsFor(1e12, count: 4).problem, 'Too large for colour bands');
    });
  });

  group('SMD resistor codes', () {
    test('3 digit codes', () {
      expect(readSmdCode('472').value!.value, '4.7 kΩ');
      expect(readSmdCode('101').value!.ohms, 100);
      expect(readSmdCode('R47').value!.ohms, 0.47);
      expect(readSmdCode('4R7').value!.ohms, 4.7);
      expect(readSmdCode('472').value!.kind, '3 digit code');
      expect(readSmdCode('000').value!.kind, 'Zero ohm link');
    });

    test('4 digit codes', () {
      expect(readSmdCode('4701').value!.value, '4.7 kΩ');
      expect(readSmdCode('1002').value!.ohms, 10000);
      expect(readSmdCode('10R0').value!.ohms, 10);
      expect(readSmdCode('4701').value!.tolerance, 1);
    });

    test('EIA-96 codes follow the E96 table', () {
      expect(eia96Values, hasLength(96));
      expect(readSmdCode('01C').value!.value, '10 kΩ');
      expect(readSmdCode('01c').value!.ohms, 10000);
      expect(readSmdCode('68X').value!.value, '49.9 Ω');
      expect(readSmdCode('96D').value!.value, '976 kΩ');
      expect(readSmdCode('44A').value!.ohms, 280);
      expect(readSmdCode('01C').value!.kind, 'EIA-96 code');
    });

    test('codes that do not read say what to try', () {
      expect(readSmdCode('').missing, 'Enter the code printed on the part');
      expect(readSmdCode('97A').problem, 'Try a code like 472, 4701 or 01C');
      expect(readSmdCode('01Q').problem, isNotNull);
      expect(readSmdCode('hello').problem, isNotNull);
    });
  });

  group('Ohm\'s law', () {
    test('each pair of inputs gives the other two', () {
      final vr = solveOhmsLaw(volts: 12, ohms: 100).value!;
      expect(vr.amps, closeTo(0.12, 1e-12));
      expect(vr.watts, closeTo(1.44, 1e-12));
      final vi = solveOhmsLaw(volts: 5, amps: 0.02).value!;
      expect(vi.ohms, closeTo(250, 1e-9));
      expect(vi.watts, closeTo(0.1, 1e-12));
      final vp = solveOhmsLaw(volts: 230, watts: 1000).value!;
      expect(vp.amps, closeTo(4.3478, 1e-4));
      expect(vp.ohms, closeTo(52.9, 1e-9));
      final ir = solveOhmsLaw(amps: 0.5, ohms: 10).value!;
      expect(ir.volts, 5);
      expect(ir.watts, 2.5);
      final ip = solveOhmsLaw(amps: 2, watts: 8).value!;
      expect(ip.volts, 4);
      expect(ip.ohms, 2);
      final rp = solveOhmsLaw(ohms: 100, watts: 1).value!;
      expect(rp.volts, closeTo(10, 1e-12));
      expect(rp.amps, closeTo(0.1, 1e-12));
    });

    test('anything but two inputs says why', () {
      expect(
        solveOhmsLaw(volts: 5).missing,
        'Enter any two of the four values',
      );
      expect(
        solveOhmsLaw(volts: 5, amps: 1, ohms: 5).problem,
        'Enter only two values. Clear the others to work them out',
      );
      expect(
        solveOhmsLaw(volts: 0, amps: 1).problem,
        'Enter values above zero',
      );
    });
  });

  group('LED series resistor', () {
    test('5 V, 2 V LED at 20 mA needs 150 Ω, an E12 value', () {
      final r = ledResistor(
        supplyVolts: 5,
        forwardVolts: 2,
        milliamps: 20,
      ).value!;
      expect(r.exact, closeTo(150, 1e-9));
      expect(r.standard, 150);
      expect(r.watts, closeTo(0.06, 1e-9));
      expect(r.rating, ResistorRating.eighth);
    });

    test('an exact value between E12 steps goes up to the next', () {
      final r = ledResistor(
        supplyVolts: 5,
        forwardVolts: 2,
        milliamps: 15,
      ).value!;
      expect(r.exact, closeTo(200, 1e-9));
      expect(r.standard, 220);
      expect(r.amps, closeTo(3 / 220, 1e-12));
      expect(r.watts, closeTo(9 / 220, 1e-12));
    });

    test('LEDs in series share the supply', () {
      final r = ledResistor(
        supplyVolts: 12,
        forwardVolts: 3.2,
        milliamps: 20,
        count: 3,
      ).value!;
      expect(r.exact, closeTo(120, 1e-9));
      expect(r.standard, 120);
    });

    test('the rating keeps twice the heat in hand', () {
      expect(ResistorRating.forLoad(0.06), ResistorRating.eighth);
      expect(ResistorRating.forLoad(0.1), ResistorRating.quarter);
      expect(ResistorRating.forLoad(0.3), ResistorRating.one);
      expect(
        ledResistor(
          supplyVolts: 24,
          forwardVolts: 2,
          milliamps: 1000,
        ).value!.rating,
        isNull,
      );
    });

    test('a supply too low for the LEDs is a plain error', () {
      expect(
        ledResistor(supplyVolts: 3, forwardVolts: 3.2, milliamps: 20).problem,
        'The supply is lower than the LED needs',
      );
      expect(
        ledResistor(
          supplyVolts: 9,
          forwardVolts: 3,
          milliamps: 20,
          count: 3,
        ).problem,
        'The supply is lower than the LED needs',
      );
      expect(
        ledResistor(forwardVolts: 2, milliamps: 20).missing,
        'Enter the supply voltage',
      );
    });
  });

  group('voltage divider', () {
    test('12 V across 10k and 10k gives 6 V', () {
      expect(solveDividerOut(vin: 12, r1: 10000, r2: 10000).value, 6);
      expect(
        solveDividerOut(vin: 5, r1: 10000, r2: 20000).value,
        closeTo(3.3333, 1e-4),
      );
    });

    test('R1 for 3.3 V from 12 V over 10k, with E12 and E24 picks', () {
      final r = solveDividerR1(vin: 12, vout: 3.3, r2: 10000).value!;
      expect(r.exact, closeTo(26363.64, 0.01));
      expect(r.e12.ohms, 27000);
      expect(r.e12.vout, closeTo(12 * 10 / 37, 1e-9));
      expect(r.e24.ohms, 27000);
      final s = solveDividerR1(vin: 12, vout: 5, r2: 10000).value!;
      expect(s.exact, closeTo(14000, 1e-9));
      expect(s.e12.ohms, 15000);
      expect(s.e24.ohms, 15000);
      expect(s.e12.vout, closeTo(4.8, 1e-9));
    });

    test('an output at or over the input is a plain error', () {
      expect(
        solveDividerR1(vin: 5, vout: 5, r2: 1000).problem,
        'The output must be lower than the input',
      );
      expect(
        solveDividerOut(vin: 5, r2: 1000).missing,
        'Enter the top resistor',
      );
    });
  });

  group('capacitor codes', () {
    test('104 is 100 nF, 0.1 µF, 100000 pF', () {
      final c = readCapacitor('104').value!;
      expect(c.picofarads, 100000);
      expect(c.value, '100 nF');
      expect(c.inEachUnit, ['100000 pF', '100 nF', '0.1 µF']);
    });

    test('values with the prefix as the point', () {
      expect(readCapacitor('4n7').value!.picofarads, 4700);
      expect(readCapacitor('4n7').value!.value, '4.7 nF');
      expect(readCapacitor('2u2').value!.value, '2.2 µF');
      expect(readCapacitor('47p').value!.value, '47 pF');
      expect(readCapacitor('100nF').value!.picofarads, 100000);
      expect(readCapacitor('0.1uF').value!.picofarads, 100000);
      expect(readCapacitor('1µF').value!.picofarads, 1e6);
    });

    test('bare numbers: whole ones in pF, decimals in µF', () {
      expect(readCapacitor('47').value!.picofarads, 47);
      expect(readCapacitor('0.1').value!.picofarads, 100000);
      expect(readCapacitor('4700').value!.picofarads, 4700);
    });

    test('small codes and tolerance letters', () {
      expect(readCapacitor('479').value!.picofarads, closeTo(4.7, 1e-12));
      expect(readCapacitor('100').value!.picofarads, 10);
      expect(readCapacitor('104K').value!.tolerance, '±10%');
      expect(readCapacitor('225j').value!.tolerance, '±5%');
      expect(
        readCapacitor('107').problem,
        'The last digit of a code is 0 to 6, 8 or 9',
      );
      expect(readCapacitor('hello').problem, isNotNull);
      expect(readCapacitor(' ').missing, 'Enter the code or value on the part');
    });

    test('value to a 3 digit code', () {
      expect(capacitorCode(100000).value!.code, '104');
      expect(capacitorCode(parseCapacitance('100n')).value!.code, '104');
      expect(capacitorCode(parseCapacitance('0.1u')).value!.code, '104');
      expect(capacitorCode(4700).value!.code, '472');
      expect(capacitorCode(2.2e6).value!.code, '225');
      expect(capacitorCode(47).value!.code, '470');
      expect(capacitorCode(4.7).value!.code, '479');
      expect(capacitorCode(0.47).value!.code, '478');
      final rounded = capacitorCode(4750).value!;
      expect(rounded.code, '482');
      expect(rounded.exact, isFalse);
      expect(
        capacitorCode(1e9).problem,
        'Too large for a code. The most is 99 µF',
      );
      expect(capacitorCode(null).missing, 'Enter the capacitance');
    });
  });

  group('battery life', () {
    test('a board awake 2 s of every minute', () {
      // (20 mA x 2 s + 0.010 mA x 58 s) / 60 s = 0.676333 mA, and
      // 2000 mAh less 20% is 1600 mAh: 1600 / 0.676333 = 2365.7 h.
      final b = batteryLife(
        capacityMah: 2000,
        awakeMilliamps: 20,
        sleepMicroamps: 10,
        awakeSeconds: 2,
        cycleSeconds: 60,
        marginPercent: 20,
      ).value!;
      expect(b.averageMilliamps, closeTo(0.676333, 1e-6));
      expect(b.hours, closeTo(2365.70, 0.01));
      expect(b.days, closeTo(98.571, 0.001));
    });

    test('always awake and always asleep', () {
      final on = batteryLife(
        capacityMah: 1000,
        awakeMilliamps: 50,
        sleepMicroamps: 0,
        awakeSeconds: 10,
        cycleSeconds: 10,
      ).value!;
      expect(on.hours, 20);
      final asleep = batteryLife(
        capacityMah: 220,
        awakeMilliamps: 0,
        sleepMicroamps: 5,
        awakeSeconds: 0,
        cycleSeconds: 60,
      ).value!;
      expect(asleep.averageMilliamps, closeTo(0.005, 1e-12));
      expect(asleep.hours, closeTo(44000, 1e-6));
    });

    test('inputs that cannot work say why', () {
      expect(
        batteryLife(
          capacityMah: 1000,
          awakeMilliamps: 20,
          sleepMicroamps: 10,
          awakeSeconds: 70,
          cycleSeconds: 60,
        ).problem,
        'The time awake cannot be longer than the cycle',
      );
      expect(batteryLife().missing, 'Enter the battery capacity');
      expect(
        batteryLife(
          capacityMah: 1000,
          awakeMilliamps: 20,
          sleepMicroamps: 10,
          awakeSeconds: 1,
          cycleSeconds: 60,
          marginPercent: 100,
        ).problem,
        'The safety margin must be from 0 to 99%',
      );
    });
  });
}
