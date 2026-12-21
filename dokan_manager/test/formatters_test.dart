import 'package:flutter_test/flutter_test.dart';
import 'package:dokan_manager/core/utils/formatters.dart';

void main() {
  group('decimalToScaledInt', () {
    test('converts a decimal string without binary floating point', () {
      expect(decimalToScaledInt('1250.25'), 12502500);
    });

    test('pads short fractional values', () {
      expect(decimalToScaledInt('7.3'), 73000);
    });

    test('rounds a fifth decimal place half-up', () {
      expect(decimalToScaledInt('1.23456'), 12346);
    });

    test('supports negative values', () {
      expect(decimalToScaledInt('-2.5'), -25000);
    });
  });

  group('scaledIntToDecimal', () {
    test('removes trailing fractional zeros', () {
      expect(scaledIntToDecimal(12502500), '1250.25');
    });

    test('supports millionth scale exchange rates', () {
      expect(scaledIntToDecimal(530150000, scale: 1000000), '530.15');
    });
  });
}
