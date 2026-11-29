import 'package:flutter_test/flutter_test.dart';
import 'package:zola_app/core/money.dart';

void main() {
  test('formats minor units without floating point', () {
    expect(const Money(1234567, 'MWK').format(), 'MWK 12,345.67');
    expect(const Money(5, 'MWK').format(), 'MWK 0.05');
    expect(const Money(1000, 'UGX').format(), 'UGX 1,000');
  });
  test('parses user input exactly', () {
    expect(Money.parseMajor('1,250.5', 'MWK'), 125050);
    expect(Money.parseMajor('10', 'MWK'), 1000);
    expect(Money.parseMajor('1.234', 'MWK'), isNull);
    expect(Money.parseMajor('abc', 'MWK'), isNull);
  });
}
