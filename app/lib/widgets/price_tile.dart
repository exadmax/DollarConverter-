import 'package:flutter/material.dart';

class PriceTile extends StatelessWidget {
  final String code;
  final String label;
  final double? price;
  final bool loading;
  final VoidCallback? onRemove;
  final VoidCallback? onAlert;
  final String? quoteDescription;
  final String? extraDetail;
  final double? changePercent;
  final int precision;

  /// Prefix shown before the formatted price, e.g. `'R\$ '` or `'US\$ '`.
  /// Leave null for index tiles, which show "pts" as a suffix instead.
  final String? currencyPrefix;

  const PriceTile({
    super.key,
    required this.code,
    required this.label,
    required this.price,
    this.loading = false,
    this.onRemove,
    this.onAlert,
    this.quoteDescription,
    this.extraDetail,
    this.changePercent,
    this.precision = 2,
    this.currencyPrefix = 'R\$ ',
  });

  @override
  Widget build(BuildContext context) {
    String formatted;
    if (price == null) {
      formatted = 'Indisponível';
    } else if (currencyPrefix != null) {
      formatted = '$currencyPrefix${price!.toStringAsFixed(precision)}';
    } else {
      formatted = '${price!.toStringAsFixed(precision)} pts';
    }
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: ListTile(
        leading: CircleAvatar(child: Text(code.characters.first)),
        title: Text('$label ($code)'),
        subtitle: loading
            ? const Text('Carregando...')
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(formatted),
                  if (changePercent case final change?)
                    Text(
                      '${change > 0 ? '+' : ''}${change.toStringAsFixed(2)}% no período da fonte',
                    ),
                  if (quoteDescription != null) Text(quoteDescription!),
                  if (extraDetail != null) Text(extraDetail!),
                ],
              ),
        trailing: onRemove == null && onAlert == null
            ? null
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (onAlert != null)
                    IconButton(
                      icon: const Icon(Icons.notifications_none),
                      tooltip: 'Criar alerta para $code',
                      onPressed: onAlert,
                    ),
                  if (onRemove != null)
                    IconButton(
                      icon: const Icon(Icons.close),
                      tooltip: 'Remover',
                      onPressed: onRemove,
                    ),
                ],
              ),
      ),
    );
  }
}
