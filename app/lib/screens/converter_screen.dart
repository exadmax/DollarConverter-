import 'package:flutter/material.dart';

import '../models/market_data.dart';
import '../services/quote_cache.dart';
import '../services/exchange_service.dart';

class ConverterScreen extends StatefulWidget {
  const ConverterScreen({super.key});

  @override
  State<ConverterScreen> createState() => _ConverterScreenState();
}

class _ConverterScreenState extends State<ConverterScreen> {
  final _exchange = ExchangeService();
  final _cache = QuoteCache();
  final _valueController = TextEditingController(text: '1');
  String _from = 'USD';
  String _to = 'BRL';
  String _result = '';
  bool _loading = false;

  @override
  void dispose() {
    _valueController.dispose();
    super.dispose();
  }

  Future<void> _convert() async {
    final value = double.tryParse(_valueController.text.replaceAll(',', '.'));
    if (value == null || !value.isFinite || value < 0) {
      setState(() => _result = 'Valor inválido.');
      return;
    }
    final from = _from;
    final to = _to;
    final key = 'fx:$from/$to';
    setState(() {
      _loading = true;
      _result = '';
    });
    var quote = await _cache.read(key);
    try {
      final fetched = await _exchange.getConversionQuote(from, to);
      final at = fetched.observedAt;
      if (from == to ||
          quote == null ||
          (at != null && !at.isBefore(quote.observedAt!))) {
        quote = fetched;
        await _cache.save(key, fetched);
      }
    } catch (_) {
      // Keep a real prior observation, never a sample.
    }
    if (!mounted) return;
    final converted = quote == null ? null : value * quote.value;
    setState(() {
      _loading = false;
      _result = converted == null || !converted.isFinite
          ? 'Cotação indisponível.'
          : '${value.toStringAsFixed(4)} $from = ${converted.toStringAsFixed(4)} $to${from == to ? '' : '\n${quote!.description}'}';
    });
  }

  @override
  Widget build(BuildContext context) {
    final codes = currencyNames.keys.toList();
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _valueController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: 'Valor',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            initialValue: _from,
            decoration: const InputDecoration(
              labelText: 'De',
              border: OutlineInputBorder(),
            ),
            items: [
              for (final c in codes)
                DropdownMenuItem(
                  value: c,
                  child: Text('${currencyNames[c]} ($c)'),
                ),
            ],
            onChanged: _loading ? null : (v) => setState(() => _from = v!),
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            initialValue: _to,
            decoration: const InputDecoration(
              labelText: 'Para',
              border: OutlineInputBorder(),
            ),
            items: [
              for (final c in codes)
                DropdownMenuItem(
                  value: c,
                  child: Text('${currencyNames[c]} ($c)'),
                ),
            ],
            onChanged: _loading ? null : (v) => setState(() => _to = v!),
          ),
          const SizedBox(height: 24),
          FilledButton(
            onPressed: _loading ? null : _convert,
            child: _loading
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('Converter'),
          ),
          const SizedBox(height: 24),
          if (_result.isNotEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  _result,
                  style: Theme.of(context).textTheme.titleMedium,
                  textAlign: TextAlign.center,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
