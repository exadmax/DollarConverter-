import 'dart:convert';

import 'package:http/http.dart' as http;

class DividendEvent {
  final String symbol;
  final String label;
  final double? value;
  final DateTime? recordDate;
  final DateTime? exDate;
  final DateTime? paymentDate;
  final bool isFii;
  final bool paymentDateIsDeadline;
  final bool usesAdjustedValue;

  DividendEvent.fromJson(
    this.symbol,
    Map<String, dynamic> data, {
    required this.isFii,
  }) : label = switch (data['label']) {
         'JCP' => 'Juros sobre capital próprio',
         'DIVIDENDO' => 'Dividendo',
         'RENDIMENTO' => 'Rendimento',
         'AMORTIZAÇÃO' || 'AMORTIZACAO' => 'Amortização',
         final String label when label.trim().isNotEmpty => label,
         _ => 'Provento',
       },
       value = _readValue(data['rawRate']) ?? _readValue(data['rate']),
       usesAdjustedValue = _readValue(data['rawRate']) == null,
       paymentDateIsDeadline = data['paymentDateIsDeadline'] == true,
       recordDate = _readDay(data['lastDatePrior']),
       exDate = _readDay(data['exDate']),
       paymentDate = _readDay(data['paymentDate']);

  static double? _readValue(Object? raw) =>
      raw is num && raw.isFinite && raw >= 0 ? raw.toDouble() : null;

  static DateTime? _readDay(Object? raw) {
    if (raw is! String || raw.length < 10) return null;
    final parts = raw.substring(0, 10).split('-');
    if (parts.length != 3) return null;
    final year = int.tryParse(parts[0]);
    final month = int.tryParse(parts[1]);
    final day = int.tryParse(parts[2]);
    if (year == null || month == null || day == null) return null;
    // Keep the provider's calendar day; a timezone conversion could
    // render a different day for a user outside Brazil.
    final result = DateTime.utc(year, month, day);
    if (result.year != year || result.month != month || result.day != day) {
      return null;
    }
    return result;
  }
}

class DividendAgenda {
  final List<DividendEvent> events;
  final List<String> unsupported;
  final List<String> failed;
  final int requested;

  const DividendAgenda({
    required this.events,
    required this.unsupported,
    required this.failed,
    required this.requested,
  });
}

/// Read-only brapi public sandbox integration. Broader coverage requires
/// a paid token held by a server, never in the Flutter Pages bundle.
class DividendsService {
  static const publicStocks = {'PETR4', 'MGLU3', 'VALE3', 'ITUB4'};
  static const publicFiis = {'MXRF11', 'HGLG11'};
  final Future<http.Response> Function(Uri) _get;

  DividendsService({Future<http.Response> Function(Uri)? get})
    : _get = get ?? http.get;

  Future<DividendAgenda> load(
    Iterable<String> followed, {
    required DateTime today,
  }) async {
    final symbols = followed
        .map((ticker) => ticker.trim().toUpperCase())
        .where((ticker) => ticker.isNotEmpty)
        .toSet();
    final stocks = symbols.where(publicStocks.contains).toList();
    final fiis = symbols.where(publicFiis.contains).toList();
    final unsupported = symbols.difference({...stocks, ...fiis}).toList();
    final start = DateTime.utc(
      today.year,
      today.month,
      today.day,
    ).subtract(const Duration(days: 90)).toIso8601String().substring(0, 10);
    final events = <DividendEvent>[];
    final failed = <String>[];
    Future<void> loadGroup(List<String> group, {required bool isFii}) async {
      if (group.isEmpty) return;
      try {
        final result = await _fetch(group, start: start, isFii: isFii);
        events.addAll(result.events);
        failed.addAll(result.failed);
      } catch (_) {
        failed.addAll(group);
      }
    }

    // brapi's public endpoint has a concurrency limit of one.
    await loadGroup(stocks, isFii: false);
    await loadGroup(fiis, isFii: true);
    return DividendAgenda(
      events: List.unmodifiable(events),
      unsupported: List.unmodifiable(unsupported),
      failed: List.unmodifiable(failed),
      requested: stocks.length + fiis.length,
    );
  }

  Future<({List<DividendEvent> events, List<String> failed})> _fetch(
    List<String> tickers, {
    required String start,
    required bool isFii,
  }) async {
    final path = '/api/v2/${isFii ? 'fii' : 'stocks'}/dividends';
    final uri = Uri.https('brapi.dev', path, {
      'symbols': tickers.join(','),
      'startDate': start,
    });
    final response = await _get(uri).timeout(const Duration(seconds: 10));
    if (response.statusCode != 200) {
      throw StateError('Resposta brapi: ${response.statusCode}');
    }
    final data = jsonDecode(utf8.decode(response.bodyBytes));
    if (data is! Map || data['error'] == true) {
      throw const FormatException('Resposta inválida');
    }
    final rows = data[isFii ? 'dividends' : 'results'];
    if (rows is! List) throw const FormatException('Proventos ausentes');
    final events = <DividendEvent>[];
    final seen = <String>{};
    if (isFii) {
      for (final row in rows) {
        if (row is! Map<String, dynamic> ||
            row['symbol'] is! String ||
            !tickers.contains(row['symbol'])) {
          throw const FormatException('Provento de FII inválido');
        }
        events.add(
          DividendEvent.fromJson(row['symbol'] as String, row, isFii: true),
        );
      }
      // This endpoint is a flat list. A fund omitted from a successful
      // response can legitimately have no events for the requested period.
      seen.addAll(tickers);
    } else {
      for (final row in rows) {
        if (row is! Map || !tickers.contains(row['requestedSymbol'])) continue;
        final symbol = row['symbol'];
        final details = row['data'];
        if (symbol is! String || details is! Map) continue;
        final dividends = details['cashDividends'];
        if (dividends is! List ||
            !dividends.every((item) => item is Map<String, dynamic>)) {
          continue;
        }
        seen.add(row['requestedSymbol'] as String);
        for (final item in dividends.cast<Map<String, dynamic>>()) {
          events.add(DividendEvent.fromJson(symbol, item, isFii: false));
        }
      }
    }
    return (
      events: events,
      failed: tickers.where((ticker) => !seen.contains(ticker)).toList(),
    );
  }
}
