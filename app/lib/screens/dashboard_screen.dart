import 'dart:async';

import 'package:flutter/material.dart';

import '../models/market_data.dart';
import '../models/quote_snapshot.dart';
import '../services/alerts_service.dart';
import '../services/b3_service.dart';
import '../services/exchange_service.dart';
import '../services/quote_cache.dart';
import '../services/watchlist_service.dart';
import '../widgets/price_tile.dart';
import 'alerts_screen.dart';

enum _Group { all, travel, b3, crypto, others }

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key, this.fetchCurrency, this.fetchMarket});

  final Future<QuoteSnapshot> Function(String)? fetchCurrency;
  final Future<QuoteSnapshot> Function(String)? fetchMarket;

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  final _watchlist = WatchlistService();
  final _exchange = ExchangeService();
  final _b3 = B3Service();
  final _cache = QuoteCache();
  final _quotes = <String, QuoteSnapshot>{};
  List<String> _currencies = [];
  List<String> _stocks = [];
  List<String> _usStocks = [];
  _Group _group = _Group.all;
  bool _loading = true;
  Future<void>? _refreshInFlight;
  Timer? _timer;

  static const _travel = {
    'USD',
    'EUR',
    'JPY',
    'GBP',
    'CAD',
    'AUD',
    'NZD',
    'CHF',
    'CNY',
    'HKD',
    'ARS',
    'CLP',
    'UYU',
    'PEN',
    'COP',
    'MXN',
    'KRW',
    'THB',
    'SGD',
    'AED',
    'ZAR',
    'PLN',
    'SEK',
    'NOK',
    'DKK',
    'INR',
    'TWD',
    'IDR',
    'TRY',
    'BRL',
  };
  static const _alertSymbols = {'USD', 'EUR', 'JPY'};

  @override
  void initState() {
    super.initState();
    unawaited(_refreshPrices());
    _timer = Timer.periodic(
      const Duration(minutes: 5),
      (_) => _refreshPrices(),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _refreshPrices() => _refreshInFlight ??= _readQuotes()
      .whenComplete(() => _refreshInFlight = null);

  Future<void> _readQuotes() async {
    if (!mounted) return;
    setState(() => _loading = true);
    try {
      final current = await Future.wait([
        _watchlist.loadCurrencies(),
        _watchlist.loadStocks(),
        _watchlist.loadUsStocks(),
      ]);
      if (!mounted) return;
      setState(() {
        _currencies = current[0];
        _stocks = current[1];
        _usStocks = current[2];
      });
    } catch (_) {
      // Keep the in-memory watchlist if browser storage is blocked.
    }
    Future<void> read(
      String key,
      Future<QuoteSnapshot> Function() fetch,
    ) async {
      QuoteSnapshot? quote;
      try {
        quote = await fetch();
        if (quote.observedAt == null) {
          quote = await _cache.read(key) ?? quote;
        } else {
          final previous = await _cache.read(key);
          if (previous != null &&
              quote.observedAt!.isBefore(previous.observedAt!)) {
            quote = previous;
          } else {
            await _cache.save(key, quote);
          }
        }
      } catch (_) {
        quote = await _cache.read(key);
      }
      if (!mounted) return;
      setState(() {
        if (quote == null) {
          _quotes.remove(key);
        } else {
          _quotes[key] = quote;
        }
      });
    }

    final jobs = <Future<void> Function()>[
      for (final code in _currencies)
        () => read(
          'fx:$code',
          () =>
              widget.fetchCurrency?.call(code) ??
              _exchange.getConversionQuote(code, 'BRL'),
        ),
      for (final ticker in {...indexLabels.keys, ..._stocks, ..._usStocks})
        () => read(
          'market:$ticker',
          () => widget.fetchMarket?.call(ticker) ?? _b3.fetchQuote(ticker),
        ),
    ];
    // Avoid flooding the quote providers while keeping slow requests parallel.
    for (var i = 0; i < jobs.length; i += 4) {
      if (!mounted) return;
      await Future.wait(jobs.skip(i).take(4).map((job) => job()));
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<String?> _promptForCode(String title, String hint) async {
    String value = '';
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(
          onChanged: (text) => value = text,
          autofocus: true,
          textCapitalization: TextCapitalization.characters,
          decoration: InputDecoration(hintText: hint),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, value.trim().toUpperCase()),
            child: const Text('Adicionar'),
          ),
        ],
      ),
    );
  }

  Future<void> _add({
    required String title,
    required String hint,
    required bool currency,
    bool us = false,
  }) async {
    final code = await _promptForCode(title, hint);
    if (code == null || !mounted) return;
    if (!RegExp(r'^[A-Z0-9][A-Z0-9.-]{0,14}$').hasMatch(code)) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Código inválido.')));
      return;
    }
    try {
      if (currency) {
        await _exchange.getConversionQuote(code, 'BRL');
        final list = await _watchlist.addCurrency(code);
        if (mounted) setState(() => _currencies = list);
      } else {
        await _b3.fetchQuote(code);
        final list = us
            ? await _watchlist.addUsStock(code)
            : await _watchlist.addStock(code);
        if (mounted) {
          setState(() {
            if (us) {
              _usStocks = list;
            } else {
              _stocks = list;
            }
          });
        }
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Código inválido ou cotação indisponível.'),
          ),
        );
      }
      return;
    }
    await _refreshInFlight;
    await _refreshPrices();
  }

  Future<void> _remove(
    String code, {
    bool currency = false,
    bool us = false,
  }) async {
    final list = currency
        ? await _watchlist.removeCurrency(code)
        : us
        ? await _watchlist.removeUsStock(code)
        : await _watchlist.removeStock(code);
    if (!mounted) return;
    setState(() {
      if (currency) {
        _currencies = list;
      } else if (us) {
        _usStocks = list;
      } else {
        _stocks = list;
      }
    });
  }

  void _openAlerts([String? code]) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => Scaffold(
          appBar: AppBar(title: const Text('Meus alertas')),
          body: AlertsScreen(initialSymbol: code),
        ),
      ),
    );
  }

  String? _distance(String symbol, QuoteSnapshot? q) {
    if (q == null ||
        q.saved ||
        q.observedAt == null ||
        (q.observedAt!.isAfter(
              DateTime.now().add(const Duration(seconds: 30)),
            ) ||
            DateTime.now().difference(q.observedAt!) >
                const Duration(minutes: 20))) {
      return null;
    }
    final goals = AlertsSession.shared.alerts
        .where((a) => a.status == 'active' && a.symbol == symbol)
        .toList();
    if (goals.isEmpty) return null;
    goals.sort(
      (a, b) =>
          (q.value - a.target).abs().compareTo((q.value - b.target).abs()),
    );
    final goal = goals.first;
    final reached = goal.direction == 'above'
        ? q.value >= goal.target
        : q.value <= goal.target;
    final percent = ((q.value - goal.target).abs() / q.value * 100)
        .toStringAsFixed(2)
        .replaceAll('.', ',');
    return reached
        ? 'Preço no lado da meta · confira o alerta'
        : 'Meta mais próxima: $percent% ${goal.direction == 'above' ? 'acima' : 'abaixo'}';
  }

  Widget _section(
    BuildContext context,
    String title,
    List<Widget> items, [
    VoidCallback? add,
  ]) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              if (add != null)
                IconButton(
                  tooltip: 'Adicionar a $title',
                  icon: const Icon(Icons.add_circle_outline),
                  onPressed: add,
                ),
            ],
          ),
        ),
        if (items.isEmpty)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('Nenhum ativo nesta lista.'),
          ),
        ...items,
      ],
    ),
  );

  Widget _fx(String code) {
    final quote = _quotes['fx:$code'];
    return PriceTile(
      code: code,
      label: _watchlist.currencyLabel(code),
      price: quote?.value,
      precision: (quote?.value ?? 1) < 1 ? 4 : 2,
      quoteDescription: quote?.description,
      changePercent: quote?.changePercent,
      extraDetail: _distance(code, quote),
      loading: _loading && quote == null,
      onAlert: _alertSymbols.contains(code) ? () => _openAlerts(code) : null,
      onRemove: () => _remove(code, currency: true),
    );
  }

  Widget _market(
    String ticker,
    String label, {
    bool index = false,
    bool us = false,
  }) {
    final quote = _quotes['market:$ticker'];
    return PriceTile(
      code: ticker == '^BVSP' ? 'IBOV' : ticker.replaceAll('^', ''),
      label: label,
      price: quote?.value,
      quoteDescription: quote?.description,
      changePercent: quote?.changePercent,
      loading: _loading && quote == null,
      currencyPrefix: index ? null : (us ? 'US\$ ' : 'R\$ '),
      onRemove: index ? null : () => _remove(ticker, us: us),
    );
  }

  @override
  Widget build(BuildContext context) {
    const names = <_Group, String>{
      _Group.all: 'Tudo',
      _Group.travel: 'Viagem',
      _Group.b3: 'B3',
      _Group.crypto: 'Cripto',
      _Group.others: 'EUA e índices',
    };
    final travel = _currencies.where(_travel.contains);
    final crypto = _currencies.where((code) => !_travel.contains(code));
    return ListenableBuilder(
      listenable: AlertsSession.shared,
      builder: (context, _) => RefreshIndicator(
        onRefresh: _refreshPrices,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Minha lista',
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                  ),
                  if (_loading)
                    const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  IconButton(
                    tooltip: 'Atualizar cotações',
                    onPressed: _loading ? null : _refreshPrices,
                    icon: const Icon(Icons.refresh),
                  ),
                  IconButton(
                    tooltip: 'Meus alertas',
                    onPressed: _openAlerts,
                    icon: const Icon(Icons.notifications_outlined),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Wrap(
                spacing: 8,
                children: [
                  for (final entry in names.entries)
                    ChoiceChip(
                      label: Text(entry.value),
                      selected: _group == entry.key,
                      onSelected: (_) => setState(() => _group = entry.key),
                    ),
                ],
              ),
            ),
            if (_group == _Group.all || _group == _Group.travel)
              _section(
                context,
                'Viagem e câmbio',
                [for (final code in travel) _fx(code)],
                () => _add(
                  title: 'Adicionar moeda',
                  hint: 'Ex.: EUR ou JPY',
                  currency: true,
                ),
              ),
            if (_group == _Group.all || _group == _Group.crypto)
              _section(
                context,
                'Cripto e outras moedas',
                [for (final code in crypto) _fx(code)],
                () => _add(
                  title: 'Adicionar moeda ou cripto',
                  hint: 'Ex.: BTC ou ETH',
                  currency: true,
                ),
              ),
            if (_group == _Group.all || _group == _Group.b3)
              _section(
                context,
                'Ativos da B3',
                [
                  for (final ticker in _stocks)
                    _market(ticker, b3Stocks[ticker]?.name ?? ticker),
                ],
                () => _add(
                  title: 'Adicionar ação/FII da B3',
                  hint: 'Ex.: TAEE11',
                  currency: false,
                ),
              ),
            if (_group == _Group.all || _group == _Group.others) ...[
              _section(context, 'Índices', [
                for (final entry in indexLabels.entries)
                  _market(entry.key, entry.value, index: true),
              ]),
              _section(
                context,
                'Ações dos EUA',
                [
                  for (final ticker in _usStocks)
                    _market(ticker, spStocks[ticker]?.name ?? ticker, us: true),
                ],
                () => _add(
                  title: 'Adicionar ação americana',
                  hint: 'Ex.: AAPL',
                  currency: false,
                  us: true,
                ),
              ),
            ],
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}
