import 'package:flutter/material.dart';

import '../services/dividends_service.dart';
import '../services/watchlist_service.dart';

enum _Period {
  upcoming('Próximos'),
  recent('Histórico (90 dias)'),
  noDate('Sem data');

  const _Period(this.label);
  final String label;
}

class DividendsScreen extends StatefulWidget {
  const DividendsScreen({super.key});

  @override
  State<DividendsScreen> createState() => _DividendsScreenState();
}

class _DividendsScreenState extends State<DividendsScreen> {
  final _watchlist = WatchlistService();
  final _service = DividendsService();
  _Period _period = _Period.upcoming;
  DividendAgenda? _agenda;
  bool _loading = false;
  bool _error = false;

  Future<void> _load() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = false;
      _agenda = null;
    });
    try {
      final followed = await _watchlist.loadStocks();
      final result = await _service.load(followed, today: DateTime.now());
      if (!mounted) return;
      setState(() => _agenda = result);
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final agenda = _agenda;
    final now = DateTime.now();
    final today = DateTime.utc(now.year, now.month, now.day);
    final events =
        agenda?.events.where((event) {
          final date = event.paymentDate;
          return switch (_period) {
            _Period.upcoming => date != null && !date.isBefore(today),
            _Period.recent =>
              date != null &&
                  date.isBefore(today) &&
                  !date.isBefore(today.subtract(const Duration(days: 90))),
            _Period.noDate => date == null,
          };
        }).toList() ??
        <DividendEvent>[];
    events.sort((left, right) {
      final a = left.paymentDate;
      final b = right.paymentDate;
      if (a == null || b == null) return left.symbol.compareTo(right.symbol);
      final dateOrder = _period == _Period.recent
          ? b.compareTo(a)
          : a.compareTo(b);
      return dateOrder != 0 ? dateOrder : left.symbol.compareTo(right.symbol);
    });

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 960),
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text('Agenda de proventos', style: theme.textTheme.headlineSmall),
            const SizedBox(height: 8),
            const Text(
              'Dividendos, JCP e rendimentos em dinheiro dos ativos B3 '
              'que você acompanha. Fonte: brapi.dev.',
            ),
            const SizedBox(height: 8),
            Text(
              'Cobertura gratuita: PETR4, VALE3, ITUB4, MGLU3, MXRF11 e HGLG11. '
              'Os demais ativos exigem outro plano de dados.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.tonalIcon(
                onPressed: _loading ? null : _load,
                icon: const Icon(Icons.refresh),
                label: Text(agenda == null ? 'Consultar agenda' : 'Atualizar'),
              ),
            ),
            if (_loading) ...[
              const SizedBox(height: 16),
              const LinearProgressIndicator(
                semanticsLabel: 'Consultando proventos',
              ),
            ],
            if (_error) ...[
              const SizedBox(height: 16),
              const Text(
                'Não foi possível ler a lista de ativos. Tente novamente.',
              ),
            ],
            if (agenda != null) ...[
              const SizedBox(height: 16),
              if (agenda.unsupported.isNotEmpty)
                Text(
                  'Fora da cobertura gratuita: ${agenda.unsupported.join(', ')}.',
                ),
              if (agenda.failed.isNotEmpty)
                Text(
                  'Consulta indisponível para ${agenda.failed.join(', ')}. '
                  'Tente atualizar mais tarde.',
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              if (agenda.requested == 0)
                const Text(
                  'Siga um ativo coberto na lista de Ações B3 para ver a agenda.',
                )
              else if (agenda.failed.length < agenda.requested) ...[
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final period in _Period.values)
                      ChoiceChip(
                        label: Text(period.label),
                        selected: _period == period,
                        onSelected: (selected) {
                          if (selected) setState(() => _period = period);
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                if (events.isEmpty)
                  const Text(
                    'Nenhum provento informado para este filtro nos ativos consultados.',
                  )
                else
                  for (final event in events) _DividendTile(event),
                const SizedBox(height: 8),
                Text(
                  'Confira datas e valores com a fonte oficial do ativo. '
                  'Alguns dados de FIIs podem usar a data de referência do informe.',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _DividendTile extends StatelessWidget {
  final DividendEvent event;

  const _DividendTile(this.event);

  @override
  Widget build(BuildContext context) {
    final value = event.value;
    final formatted = value == null ? null : _formatBrl(value);
    final unit = event.isFii ? 'cota' : 'ação';
    final payment = event.paymentDateIsDeadline ? 'Pagamento até' : 'Pagamento';
    final adjusted = event.usesAdjustedValue ? ' (valor ajustado)' : '';
    final amount = formatted == null
        ? 'Valor não informado'
        : 'R\$ $formatted por $unit$adjusted';
    return Card(
      child: ListTile(
        leading: Icon(event.isFii ? Icons.apartment : Icons.show_chart),
        title: Text('${event.symbol} · ${event.label}'),
        subtitle: Text(
          '$payment: ${_date(event.paymentDate)}\n'
          'Data-com: ${_date(event.recordDate)} · Data ex: ${_date(event.exDate)}\n'
          '$amount',
        ),
        isThreeLine: true,
      ),
    );
  }

  String _formatBrl(double value) {
    final parts = value.toStringAsFixed(8).split('.');
    if (parts.length != 2) return value.toString();
    final decimals = parts[1].replaceFirst(RegExp(r'0+$'), '').padRight(2, '0');
    return '${parts[0]},$decimals';
  }

  String _date(DateTime? value) {
    if (value == null) return 'não informada';
    return '${value.day.toString().padLeft(2, '0')}/'
        '${value.month.toString().padLeft(2, '0')}/${value.year}';
  }
}
