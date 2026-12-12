import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:investwatch/services/dividends_service.dart';

void main() {
  final today = DateTime.utc(2026, 12, 12);

  test('only queries supported followed tickers; reads both formats', () async {
    final calls = <Uri>[];
    final service = DividendsService(
      get: (uri) async {
        calls.add(uri);
        if (uri.path.endsWith('stocks/dividends')) {
          return http.Response(
            jsonEncode({
              'results': [
                {
                  'requestedSymbol': 'PETR4',
                  'symbol': 'PETR4',
                  'data': {
                    'cashDividends': [
                      {
                        'rate': 0.1234,
                        'label': 'JCP',
                        'paymentDate': '2026-12-14T03:00:00Z',
                        'lastDatePrior': '2026-11-29 00:00:00+00',
                        'exDate': null,
                      },
                      {'rate': null, 'label': 'DIVIDENDO', 'paymentDate': null},
                    ],
                  },
                },
              ],
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'dividends': [
              {
                'symbol': 'HGLG11',
                'rate': 1.0,
                'rawRate': 1.17,
                'label': 'RENDIMENTO',
                'paymentDate': '2026-12-15T03:00:00Z',
              },
            ],
          }),
          200,
        );
      },
    );
    final agenda = await service.load([
      ' petr4 ',
      'PETR4',
      'HGLG11',
      'BBAS3',
    ], today: today);
    expect(calls, hasLength(2));
    expect(calls.map((uri) => uri.queryParameters['symbols']), [
      'PETR4',
      'HGLG11',
    ]);
    expect(
      calls.every((uri) => uri.queryParameters['startDate'] == '2026-09-13'),
      isTrue,
    );
    expect(agenda.unsupported, ['BBAS3']);
    expect(agenda.failed, isEmpty);
    expect(agenda.events.map((event) => event.symbol), [
      'PETR4',
      'PETR4',
      'HGLG11',
    ]);
    expect(agenda.events.first.paymentDate, DateTime.utc(2026, 12, 14));
    expect(agenda.events.first.recordDate, DateTime.utc(2026, 11, 29));
    expect(agenda.events.first.exDate, isNull);
    expect(agenda.events[1].paymentDate, isNull);
    expect(agenda.events[1].value, isNull);
    expect(agenda.events.last.value, 1.17);
  });

  test('failure and genuine no-events responses stay distinct', () async {
    final service = DividendsService(
      get: (uri) async {
        if (uri.path.endsWith('stocks/dividends')) {
          return http.Response('{}', 429);
        }
        return http.Response('{"dividends":[]}', 200);
      },
    );
    final agenda = await service.load(['ITUB4', 'HGLG11'], today: today);
    expect(agenda.requested, 2);
    expect(agenda.failed, ['ITUB4']);
    expect(agenda.events, isEmpty);
  });

  test(
    'missing requested stock is a partial failure, not no dividends',
    () async {
      final service = DividendsService(
        get: (_) async => http.Response(
          '{"results":[{"requestedSymbol":"VALE3","symbol":"VALE3","data":{"cashDividends":[]}}]}',
          200,
        ),
      );
      final agenda = await service.load(['VALE3', 'PETR4'], today: today);
      expect(agenda.failed, ['PETR4']);
      expect(agenda.events, isEmpty);
    },
  );
}
