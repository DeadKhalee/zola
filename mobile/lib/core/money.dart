/// Money is integer minor units + ISO 4217 code. Never doubles.
const _exponent = {'MWK': 2, 'USD': 2, 'EUR': 2, 'GBP': 2, 'ZAR': 2, 'ZMW': 2, 'KES': 2, 'TZS': 2, 'UGX': 0, 'NGN': 2, 'GHS': 2, 'MZN': 2};

class Money {
  final int minor;
  final String currency;
  const Money(this.minor, this.currency);

  factory Money.fromJson(Map<String, dynamic> j) => Money((j['amount_minor'] as num).toInt(), j['currency'] as String);

  String format() {
    final e = _exponent[currency] ?? 2;
    final base = _pow10(e);
    final abs = minor.abs();
    final whole = (abs ~/ base).toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
    final frac = e == 0 ? '' : '.${(abs % base).toString().padLeft(e, '0')}';
    return '${minor < 0 ? '-' : ''}$currency $whole$frac';
  }

  /// Parse a user-typed major-unit amount like "1,250.50" into minor units without floating point.
  static int? parseMajor(String input, String currency) {
    final e = _exponent[currency] ?? 2;
    final s = input.trim().replaceAll(',', '');
    final m = RegExp(r'^(\d+)(?:\.(\d{1,' '$e' r'}))?$').firstMatch(s);
    if (m == null) return null;
    final whole = int.parse(m.group(1)!);
    final fracStr = (m.group(2) ?? '').padRight(e, '0');
    final frac = e == 0 ? 0 : int.parse(fracStr);
    return whole * _pow10(e) + frac;
  }

  static int _pow10(int e) {
    var r = 1;
    for (var i = 0; i < e; i++) {
      r *= 10;
    }
    return r;
  }
}
