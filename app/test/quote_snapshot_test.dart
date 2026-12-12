import 'package:flutter_test/flutter_test.dart';
import 'package:investwatch/models/quote_snapshot.dart';

void main() {
  test('uses provider epoch, not refresh time', () {
    final snapshot = QuoteSnapshot(
      value: 5.12,
      source: 'AwesomeAPI',
      observedAt: QuoteSnapshot.epochSeconds('1797076800'),
    );
    final cached = QuoteSnapshot.fromCache(snapshot.toJson())!;
    expect(cached.saved, isTrue);
    expect(cached.observedAt, snapshot.observedAt);
    expect(cached.description, contains('Última cotação salva'));
  });

  test('rejects rates without an original time or with invalid prices', () {
    expect(QuoteSnapshot.epochSeconds('not-a-date'), isNull);
    expect(QuoteSnapshot.finiteNumber('NaN'), isNull);
    expect(QuoteSnapshot.finiteNumber('Infinity'), isNull);
    expect(
      QuoteSnapshot.fromCache({'value': 5, 'source': 'AwesomeAPI'}),
      isNull,
    );
  });
}
