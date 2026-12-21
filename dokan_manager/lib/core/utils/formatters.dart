import 'package:intl/intl.dart';

String money(num value, {String currency = 'YER'}) {
  final formatter = NumberFormat('#,##0.##', 'en');
  return '${formatter.format(value)} $currency';
}

String dateTime(DateTime value) => DateFormat('yyyy/MM/dd - HH:mm', 'ar').format(value.toLocal());

/// Parse a decimal string or JSON number into an integer scaled amount.
/// Financial calculations in the POS use integer ten-thousandths / millionths.
int decimalToScaledInt(Object? value, {int scale = 10000}) {
  final text = value?.toString().trim() ?? '0';
  final negative = text.startsWith('-');
  final unsigned = text.replaceFirst(RegExp(r'^[+-]'), '');
  final parts = unsigned.split('.');
  final decimals = scale.toString().length - 1;
  final whole = int.tryParse(parts.first.isEmpty ? '0' : parts.first) ?? 0;
  final fraction = parts.length > 1 ? parts[1] : '';
  final padded = (fraction + ('0' * decimals)).substring(0, decimals);
  var result = whole * scale + (int.tryParse(padded) ?? 0);
  if (fraction.length > decimals && int.parse(fraction[decimals]) >= 5) result++;
  return negative ? -result : result;
}

String scaledIntToDecimal(int value, {int scale = 10000}) {
  final decimals = scale.toString().length - 1;
  final negative = value < 0;
  final absolute = value.abs();
  final whole = absolute ~/ scale;
  final fraction = (absolute % scale).toString().padLeft(decimals, '0').replaceFirst(RegExp(r'0+$'), '');
  return '${negative ? '-' : ''}$whole${fraction.isEmpty ? '' : '.$fraction'}';
}

String moneyScaled(int value, {String currency = 'YER', int scale = 10000}) {
  final decimals = scale.toString().length - 1;
  final absolute = value.abs();
  final whole = NumberFormat('#,##0', 'en').format(absolute ~/ scale);
  final fraction = (absolute % scale).toString().padLeft(decimals, '0').replaceFirst(RegExp(r'0+$'), '');
  final formatted = fraction.isEmpty ? whole : '$whole.$fraction';
  return '${value < 0 ? '-' : ''}$formatted $currency';
}
