import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

const alertSymbols = ['USD', 'EUR', 'JPY'];
const configuredAlertsApi = String.fromEnvironment('INVESTWATCH_ALERT_API');

String formatAlertDecimal(num value, int precision) {
  final parts = value.toStringAsFixed(precision).split('.');
  final whole = parts.first.replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => '.',
  );
  return parts.length == 1 ? whole : '$whole,${parts.last}';
}

String formatAlertPrice(num price, String symbol) =>
    'R\$ ${formatAlertDecimal(price, symbol == 'JPY' ? 5 : 4)}';

double? parseAlertPositive(String input) {
  final normalized = input.trim().replaceAll(',', '.');
  if (!RegExp(r'^(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)$').hasMatch(normalized)) {
    return null;
  }
  final fractions = normalized.split('.');
  if (fractions.length == 2 &&
      fractions.last.replaceFirst(RegExp(r'0+$'), '').length > 8) {
    return null;
  }
  final value = double.tryParse(normalized);
  return value != null &&
          value.isFinite &&
          value >= 0.00000001 &&
          value <= 1000000000
      ? value
      : null;
}

class AlertApiError implements Exception {
  const AlertApiError(this.message);
  final String message;
  @override
  String toString() => message;
}

double _number(Object? value) {
  final n = num.tryParse(value.toString());
  if (n == null || !n.isFinite) {
    throw const FormatException('Número inválido no serviço de alertas');
  }
  return n.toDouble();
}

class PriceAlert {
  PriceAlert.fromJson(Map<String, dynamic> data)
    : id = data['id'].toString(),
      symbol = data['symbol'] as String,
      direction = data['direction'] as String,
      status = data['status'] as String,
      target = _number(data['target']),
      amount = data['amount'] == null ? null : _number(data['amount']);

  final String id, symbol, direction, status;
  final double target;
  final double? amount;
}

class AlertEvent {
  AlertEvent.fromJson(Map<String, dynamic> data)
    : symbol = data['symbol'] as String,
      direction = data['direction'] as String,
      target = _number(data['target']),
      price = _number(data['price']),
      amount = data['amount'] == null ? null : _number(data['amount']),
      totalBrl = data['total_brl'] == null ? null : _number(data['total_brl']),
      observedAt = DateTime.parse(data['observed_at'] as String).toLocal();

  final String symbol, direction;
  final double target, price;
  final double? amount, totalBrl;
  final DateTime observedAt;
}

class AlertsApi {
  AlertsApi(String url, String token, {http.Client? client})
    : _base = _parseBase(url),
      _token = token.trim(),
      _client = client ?? http.Client() {
    if (_token.isEmpty || RegExp(r'\s').hasMatch(_token)) {
      _client.close();
      throw const AlertApiError('Informe um token de acesso válido.');
    }
  }

  final Uri _base;
  final String _token;
  final http.Client _client;

  static Uri _parseBase(String raw) {
    final value = Uri.tryParse(raw.trim());
    if (value == null ||
        value.host.isEmpty ||
        value.userInfo.isNotEmpty ||
        value.hasQuery ||
        value.hasFragment ||
        value.path.contains('..')) {
      throw const AlertApiError('Informe a URL base do serviço de alertas.');
    }
    final local = ['localhost', '127.0.0.1', '::1'].contains(value.host);
    if (value.scheme != 'https' && !(local && value.scheme == 'http')) {
      throw const AlertApiError(
        'Use HTTPS. HTTP é permitido apenas em localhost para testes.',
      );
    }
    return value;
  }

  Future<Map<String, dynamic>> _request(
    String method,
    String path, [
    Map<String, Object?>? body,
  ]) async {
    final prefix = _base.path.replaceFirst(RegExp(r'/+$'), '');
    final url = _base.replace(path: '$prefix/api/$path');
    // Avoid following a redirect that could send a credential to another host.
    final request = http.Request(method, url)..followRedirects = false;
    request.headers['Authorization'] = 'Bearer $_token';
    request.headers['Accept'] = 'application/json';
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }

    try {
      final response = await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 12));
      if (response.statusCode == 401 || response.statusCode == 403) {
        throw const AlertApiError('Acesso negado. Confira o token e a URL.');
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        if (response.statusCode == 400 || response.statusCode == 404) {
          String? problem;
          try {
            final decoded = jsonDecode(utf8.decode(response.bodyBytes));
            if (decoded is Map && decoded['error'] is String) {
              problem = decoded['error'] as String;
            }
          } catch (_) {
            // Non-JSON response, e.g. from a reverse proxy.
          }
          if (problem != null && problem.isNotEmpty && problem.length <= 180) {
            throw AlertApiError(problem);
          }
        }
        throw AlertApiError('O serviço retornou HTTP ${response.statusCode}.');
      }
      if (response.bodyBytes.isEmpty) return {};
      return jsonDecode(utf8.decode(response.bodyBytes))
          as Map<String, dynamic>;
    } on TimeoutException {
      throw const AlertApiError(
        'O serviço demorou a responder. Tente novamente.',
      );
    } on http.ClientException {
      throw const AlertApiError(
        'Não conectou ao serviço. Confira a URL, a rede e a permissão de origem (CORS).',
      );
    }
  }

  Future<List<PriceAlert>> getAlerts() async =>
      ((await _request('GET', 'alerts'))['alerts'] as List)
          .map((item) => PriceAlert.fromJson(item as Map<String, dynamic>))
          .toList(growable: false);

  Future<List<AlertEvent>> getEvents() async =>
      ((await _request('GET', 'events'))['events'] as List)
          .map((item) => AlertEvent.fromJson(item as Map<String, dynamic>))
          .toList(growable: false)
        ..sort((a, b) => b.observedAt.compareTo(a.observedAt));

  Future<void> create(
    String symbol,
    String direction,
    double target,
    double? amount,
  ) async {
    await _request('POST', 'alerts', {
      'symbol': symbol,
      'direction': direction,
      'target': target,
      'amount': ?amount,
    });
  }

  Future<void> setStatus(String id, String status) async {
    await _request('PATCH', 'alerts/${_safeId(id)}', {'status': status});
  }

  Future<void> delete(String id) async {
    await _request('DELETE', 'alerts/${_safeId(id)}');
  }

  String _safeId(String id) {
    if (!RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(id)) {
      throw const AlertApiError('Identificador de alerta inválido.');
    }
    return id;
  }

  Future<String> pushKey() async {
    final key = (await _request('GET', 'push/key'))['public_key'];
    if (key is! String || key.isEmpty) {
      throw const AlertApiError('Notificações não configuradas no servidor.');
    }
    return key;
  }

  Future<void> subscribe(Map<String, Object?> subscription) async {
    await _request('POST', 'push/subscribe', subscription);
  }

  Future<void> unsubscribe(String endpoint) async {
    await _request('DELETE', 'push/subscribe', {'endpoint': endpoint});
  }

  void dispose() => _client.close();
}

class AlertsSession extends ChangeNotifier {
  static final shared = AlertsSession();
  AlertsApi? _api;
  AlertsApi? get api => _api;
  List<PriceAlert> alerts = const [];
  List<AlertEvent> events = const [];
  String? error, pushKey;
  bool busy = false;
  bool pushEnabled = false;

  Future<void> connect(String url, String token) async {
    if (busy) return;
    try {
      final api = AlertsApi(url, token);
      _api?.dispose();
      _api = api;
      alerts = const [];
      events = const [];
      pushKey = null;
      pushEnabled = false;
      await _run(api, () async {
        await _refresh(api);
        try {
          pushKey = await api.pushKey();
        } catch (_) {
          pushKey = null; // Alerts can work without Push.
        }
      });
      if (error != null) {
        api.dispose();
        _api = null;
        notifyListeners();
      }
    } on AlertApiError catch (e) {
      error = e.message;
      notifyListeners();
    }
  }

  void disconnect() {
    if (busy) return;
    _api?.dispose();
    _api = null;
    alerts = const [];
    events = const [];
    error = pushKey = null;
    pushEnabled = false;
    notifyListeners();
  }

  Future<void> _refresh(AlertsApi api) async {
    final newAlerts = await api.getAlerts();
    final newEvents = await api.getEvents();
    alerts = newAlerts;
    events = newEvents;
  }

  Future<bool> _run(AlertsApi api, Future<void> Function() operation) async {
    if (busy || _api != api) return false;
    busy = true;
    error = null;
    notifyListeners();
    try {
      await operation();
      return true;
    } catch (e) {
      error = e is AlertApiError
          ? e.message
          : 'Resposta inválida do serviço de alertas.';
      return false;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<bool> update([Future<void> Function(AlertsApi api)? mutation]) async {
    final api = _api;
    if (api == null) return false;
    return _run(api, () async {
      if (mutation == null) {
        await _refresh(api);
        return;
      }
      await mutation(api);
      try {
        await _refresh(api);
      } catch (_) {
        error = 'Alteração salva, mas não foi possível atualizar a central.';
      }
    });
  }

  Future<bool> enablePush(
    Future<Map<String, Object?>> Function(String key) subscribe,
  ) async {
    final api = _api;
    final key = pushKey;
    if (api == null || key == null) return false;
    return _run(api, () async {
      // Invoked without awaiting anything first: the browser requires a click.
      final subscription = await subscribe(key);
      await api.subscribe(subscription);
      pushEnabled = true;
    });
  }

  Future<bool> disablePush(
    Future<String?> Function() getEndpoint,
    Future<void> Function() revokeBrowser,
  ) async {
    final api = _api;
    if (api == null) return false;
    return _run(api, () async {
      final endpoint = await getEndpoint();
      if (endpoint != null) await api.unsubscribe(endpoint);
      await revokeBrowser();
      pushEnabled = false;
    });
  }
}
