import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:investwatch/services/alerts_service.dart';

void main() {
  test('aceita decimais de entrada em português sem NaN ou zero', () {
    expect(parseAlertPositive(' 5,20 '), 5.2);
    expect(parseAlertPositive('0,03500'), 0.035);
    expect(parseAlertPositive('NaN'), isNull);
    expect(parseAlertPositive('Infinity'), isNull);
    expect(parseAlertPositive('0'), isNull);
    expect(parseAlertPositive('-1'), isNull);
    expect(formatAlertPrice(0.03501, 'JPY'), 'R\$ 0,03501');
    expect(formatAlertDecimal(3500.5, 2), '3.500,50');
  });

  test('recusa URL sem HTTPS fora do loopback e credenciais na URL', () {
    expect(
      () => AlertsApi('http://example.test', 'token'),
      throwsA(isA<AlertApiError>()),
    );
    expect(
      () => AlertsApi('https://user:pass@example.test', 'token'),
      throwsA(isA<AlertApiError>()),
    );
  });

  test(
    'autentica, carrega regras e converte histórico com decimais em texto',
    () async {
      final api = AlertsApi(
        'https://alerts.example.test/iw/',
        'sample',
        client: MockClient((request) async {
          expect(request.headers['authorization'], 'Bearer sample');
          switch (request.url.path) {
            case '/iw/api/alerts':
              if (request.method == 'POST') {
                expect(jsonDecode(request.body), {
                  'symbol': 'JPY',
                  'direction': 'below',
                  'target': 0.04,
                  'amount': 100000,
                });
                return http.Response('{}', 201);
              }
              return http.Response(
                '{"alerts":[{"id":1,"symbol":"JPY","direction":"below","status":"triggered","target":"0.04","amount":"100000"}]}',
                200,
              );
            case '/iw/api/alerts/1':
              if (request.method == 'PATCH') {
                expect(jsonDecode(request.body), {'status': 'paused'});
              } else {
                expect(request.method, 'DELETE');
              }
              return http.Response('', 204);
            case '/iw/api/events':
              return http.Response(
                '{"events":[{"symbol":"JPY","direction":"below","target":"0.04","price":"0.035","amount":"100000","total_brl":"3500.00","observed_at":"2026-12-12T12:45:00Z"}]}',
                200,
              );
            case '/iw/api/push/subscribe':
              expect(request.method, 'DELETE');
              expect(jsonDecode(request.body), {
                'endpoint': 'https://push.example.test/a',
              });
              return http.Response('', 204);
          }
          fail('Rota não esperada: ${request.url.path}');
        }),
      );
      addTearDown(api.dispose);
      await api.create('JPY', 'below', 0.04, 100000);
      expect((await api.getAlerts()).single.id, '1');
      expect((await api.getAlerts()).single.target, 0.04);
      final event = (await api.getEvents()).single;
      expect(event.totalBrl, 3500);
      expect(event.observedAt.toUtc(), DateTime.utc(2026, 12, 12, 12, 45));
      await api.setStatus('1', 'paused');
      await api.delete('1');
      await api.unsubscribe('https://push.example.test/a');
    },
  );

  test('erro de acesso não divulga resposta nem token', () async {
    final api = AlertsApi(
      'https://alerts.example.test',
      'secret',
      client: MockClient(
        (_) async => http.Response('server body with confidential info', 401),
      ),
    );
    addTearDown(api.dispose);
    await expectLater(
      api.getAlerts(),
      throwsA(
        isA<AlertApiError>().having(
          (error) => error.message,
          'mensagem',
          contains('Acesso negado'),
        ),
      ),
    );
  });
}
