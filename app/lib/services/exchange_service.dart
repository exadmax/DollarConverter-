import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/market_data.dart';
import '../models/quote_snapshot.dart';

/// Thrown when the quote API cannot be reached (network/HTTP failure).
class QuoteApiException implements Exception {
  final String message;
  QuoteApiException(this.message);
  @override
  String toString() => message;
}

/// Thrown when a currency pair is not recognized by the API.
class InvalidPairException implements Exception {
  final String message;
  InvalidPairException(this.message);
  @override
  String toString() => message;
}

/// Fetches fiat/crypto exchange rates from AwesomeAPI and performs
/// conversions, mirroring the logic that used to live in core.py.
class ExchangeService {
  static const _baseUrl = 'https://economia.awesomeapi.com.br/json/last';

  Future<QuoteSnapshot> fetchQuote(String origem, String destino) async {
    if (origem == destino) {
      return const QuoteSnapshot(value: 1, source: 'Mesma moeda');
    }
    final uri = Uri.parse('$_baseUrl/$origem-$destino');
    late final http.Response response;
    try {
      response = await http.get(uri).timeout(const Duration(seconds: 10));
    } catch (e) {
      throw QuoteApiException('API de cotações indisponível');
    }
    if (response.statusCode == 404) {
      throw InvalidPairException('Par de moedas inválido');
    }
    if (response.statusCode != 200) {
      throw QuoteApiException('API de cotações indisponível');
    }
    final Map<String, dynamic> data = jsonDecode(response.body);
    final key = '$origem$destino';
    if (!data.containsKey(key)) {
      throw InvalidPairException('Par de moedas inválido');
    }
    final record = data[key] as Map<String, dynamic>;
    final bid = QuoteSnapshot.finiteNumber(record['bid']);
    if (bid == null || bid <= 0) {
      throw QuoteApiException('Cotação inválida');
    }
    return QuoteSnapshot(
      value: bid,
      source: 'AwesomeAPI',
      observedAt: QuoteSnapshot.epochSeconds(record['timestamp']),
      changePercent: QuoteSnapshot.finiteNumber(record['pctChange']),
    );
  }

  Future<double> getExchangeRate(String origem, String destino) async =>
      (await fetchQuote(origem, destino)).value;

  Future<QuoteSnapshot> getConversionQuote(
    String origem,
    String destino,
  ) async {
    try {
      return await fetchQuote(origem, destino);
    } on InvalidPairException {
      if (destino != 'BRL' || origem == 'BRL' || origem == 'USD') rethrow;
      final first = await fetchQuote(origem, 'USD');
      final second = await fetchQuote('USD', 'BRL');
      final a = first.observedAt;
      final b = second.observedAt;
      return QuoteSnapshot(
        value: first.value * second.value,
        source: 'AwesomeAPI via USD',
        observedAt: a == null || b == null ? null : (a.isBefore(b) ? a : b),
      );
    }
  }

  Future<double> convert(double value, String origem, String destino) async =>
      value * (await getConversionQuote(origem, destino)).value;

  /// Latest BRL price of [code]. Falls back to the last known offline
  /// value if the API is unreachable or the pair is invalid.
  Future<double> getCurrencyPriceBrl(String code) async {
    if (code == 'BRL') return 1.0;
    try {
      return await convert(1.0, code, 'BRL');
    } catch (_) {
      final hist = currencyHistoryBrl[code];
      if (hist == null || hist.isEmpty) rethrow;
      return hist.last;
    }
  }

  Future<Map<String, double>> getAllCurrencyPricesBrl(
    List<String> codes,
  ) async {
    final result = <String, double>{};
    for (final code in codes) {
      result[code] = await getCurrencyPriceBrl(code);
    }
    return result;
  }
}
