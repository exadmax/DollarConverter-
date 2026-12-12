import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/quote_snapshot.dart';

/// Only provider observations with an original timestamp are saved.
class QuoteCache {
  static const _prefix = 'investwatch_quote_v1_';

  Future<QuoteSnapshot?> read(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final value = prefs.getString('$_prefix$key');
      if (value != null) {
        return QuoteSnapshot.fromCache(
          jsonDecode(value) as Map<String, dynamic>,
        );
      }
    } catch (_) {
      // Storage can be unavailable (e.g. blocked by the browser).
    }
    return null;
  }

  Future<void> save(String key, QuoteSnapshot quote) async {
    final at = quote.observedAt;
    if (quote.saved ||
        at == null ||
        at.isAfter(DateTime.now().add(const Duration(minutes: 2)))) {
      return;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final previous = await read(key);
      if (previous != null && !at.isAfter(previous.observedAt!)) return;
      await prefs.setString('$_prefix$key', jsonEncode(quote.toJson()));
    } catch (_) {
      // A storage failure must not hide a valid current quote.
    }
  }
}
