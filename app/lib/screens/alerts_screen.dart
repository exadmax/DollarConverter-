import 'package:flutter/material.dart';

import '../services/alerts_push.dart';
import '../services/alerts_service.dart';

class AlertsScreen extends StatefulWidget {
  const AlertsScreen({super.key, this.initialSymbol});

  final String? initialSymbol;

  @override
  State<AlertsScreen> createState() => _AlertsScreenState();
}

class _AlertsScreenState extends State<AlertsScreen> {
  final session = AlertsSession.shared;
  final _apiUrl = TextEditingController(text: configuredAlertsApi);
  final _token = TextEditingController();
  final target = TextEditingController();
  final amount = TextEditingController();
  final form = GlobalKey<FormState>();
  late String symbol = alertSymbols.contains(widget.initialSymbol)
      ? widget.initialSymbol!
      : alertSymbols.first;
  String direction = 'below';

  @override
  void dispose() {
    _apiUrl.dispose();
    _token.dispose();
    target.dispose();
    amount.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    final token = _token.text;
    _token.clear();
    await session.connect(_apiUrl.text, token);
  }

  Future<void> _create() async {
    if (!form.currentState!.validate()) return;
    final selectedSymbol = symbol;
    final selectedDirection = direction;
    final selectedTarget = parseAlertPositive(target.text)!;
    final selectedAmount = parseAlertPositive(amount.text);
    final ok = await session.update(
      (api) => api.create(
        selectedSymbol,
        selectedDirection,
        selectedTarget,
        selectedAmount,
      ),
    );
    if (!mounted || !ok) return;
    target.clear();
    amount.clear();
    if (session.error == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Alerta criado.')));
    }
  }

  Future<void> _delete(PriceAlert alert) async {
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Excluir este alerta?'),
        content: Text('O alerta de ${alert.symbol} deixará de ser monitorado.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Excluir'),
          ),
        ],
      ),
    );
    if (approved == true && mounted) {
      await session.update((api) => api.delete(alert.id));
    }
  }

  Widget _connectCard() => _Section(
    title: 'Conectar ao serviço',
    children: [
      const Text(
        'O painel é estático. O serviço Python acompanha os preços mesmo com esta aba fechada, enquanto estiver online.',
      ),
      const SizedBox(height: 12),
      TextField(
        controller: _apiUrl,
        enabled: !session.busy,
        keyboardType: TextInputType.url,
        autocorrect: false,
        decoration: const InputDecoration(
          labelText: 'URL do serviço',
          hintText: 'https://alertas.exemplo.com',
          border: OutlineInputBorder(),
        ),
      ),
      const SizedBox(height: 12),
      TextField(
        controller: _token,
        enabled: !session.busy,
        obscureText: true,
        enableSuggestions: false,
        autocorrect: false,
        onSubmitted: (_) => _connect(),
        decoration: const InputDecoration(
          labelText: 'Token de acesso do piloto',
          helperText: 'Guardado só na memória desta aba.',
          border: OutlineInputBorder(),
        ),
      ),
      const SizedBox(height: 12),
      FilledButton.icon(
        onPressed: session.busy ? null : _connect,
        icon: const Icon(Icons.link),
        label: const Text('Conectar'),
      ),
    ],
  );

  Widget _createCard() => _Section(
    title: 'Criar alerta de preço',
    children: [
      const Text(
        'O aviso dispara uma vez quando uma cotação válida cruza seu alvo.',
      ),
      const SizedBox(height: 12),
      Form(
        key: form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DropdownButtonFormField<String>(
              initialValue: symbol,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Moeda',
                border: OutlineInputBorder(),
              ),
              items: const [
                DropdownMenuItem(
                  value: 'USD',
                  child: Text('USD · Dólar americano'),
                ),
                DropdownMenuItem(value: 'EUR', child: Text('EUR · Euro')),
                DropdownMenuItem(
                  value: 'JPY',
                  child: Text('JPY · Iene japonês'),
                ),
              ],
              onChanged: session.busy
                  ? null
                  : (value) => setState(() => symbol = value!),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: direction,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Disparar quando',
                border: OutlineInputBorder(),
              ),
              items: const [
                DropdownMenuItem(
                  value: 'below',
                  child: Text('Cair e atingir o preço-alvo'),
                ),
                DropdownMenuItem(
                  value: 'above',
                  child: Text('Subir e atingir o preço-alvo'),
                ),
              ],
              onChanged: session.busy
                  ? null
                  : (value) => setState(() => direction = value!),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: target,
              enabled: !session.busy,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: 'Preço-alvo em reais por 1 $symbol',
                hintText: symbol == 'JPY' ? '0,03500' : '5,20',
                border: const OutlineInputBorder(),
              ),
              validator: (value) => parseAlertPositive(value ?? '') == null
                  ? 'Use um preço positivo de até 1 bilhão de reais, com até 8 casas.'
                  : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: amount,
              enabled: !session.busy,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: 'Quantidade em $symbol (opcional)',
                hintText: symbol == 'JPY' ? '100000' : '100',
                helperText: 'Mostra no aviso o total estimado em reais.',
                helperMaxLines: 2,
                border: const OutlineInputBorder(),
              ),
              validator: (value) =>
                  (value ?? '').trim().isNotEmpty &&
                      parseAlertPositive(value!) == null
                  ? 'Use uma quantidade positiva de até 1 bilhão, com até 8 casas.'
                  : null,
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: session.busy ? null : _create,
              icon: const Icon(Icons.notifications_outlined),
              label: const Text('Criar alerta'),
            ),
          ],
        ),
      ),
    ],
  );

  Widget _rule(PriceAlert alert) {
    final status = switch (alert.status) {
      'active' => 'Ativo',
      'paused' => 'Pausado',
      'triggered' => 'Disparado',
      _ => 'Estado desconhecido',
    };
    final action = switch (alert.status) {
      'active' => 'Pausar',
      'paused' => 'Reativar',
      _ => null,
    };
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        alert.direction == 'above' ? Icons.arrow_upward : Icons.arrow_downward,
      ),
      title: Text(
        '${alert.symbol} · ${formatAlertPrice(alert.target, alert.symbol)}',
      ),
      subtitle: Text(
        alert.amount == null
            ? status
            : '$status · ${formatAlertDecimal(alert.amount!, 2)} ${alert.symbol}',
      ),
      trailing: PopupMenuButton<String>(
        enabled: !session.busy,
        tooltip: 'Opções do alerta de ${alert.symbol}',
        onSelected: (value) {
          if (value == 'delete') {
            _delete(alert);
          } else {
            session.update((api) => api.setStatus(alert.id, value));
          }
        },
        itemBuilder: (context) => [
          if (action != null)
            PopupMenuItem(
              value: alert.status == 'active' ? 'paused' : 'active',
              child: Text(action),
            ),
          const PopupMenuItem(value: 'delete', child: Text('Excluir')),
        ],
      ),
    );
  }

  Widget _event(AlertEvent event) {
    String two(int value) => value.toString().padLeft(2, '0');
    final at = event.observedAt;
    final date = '${two(at.day)}/${two(at.month)}/${at.year}';
    final time = '${two(at.hour)}:${two(at.minute)}';
    final total = event.totalBrl == null || event.amount == null
        ? ''
        : '\n${formatAlertDecimal(event.amount!, 2)} ${event.symbol} ≈ R\$ ${formatAlertDecimal(event.totalBrl!, 2)}';
    final movement = event.direction == 'above' ? 'Subiu até' : 'Caiu até';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.history),
      title: Text(
        '${event.symbol} · ${formatAlertPrice(event.price, event.symbol)}',
      ),
      subtitle: Text(
        '$movement o alvo de ${formatAlertPrice(event.target, event.symbol)} · $date $time$total',
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) {
      final connected = session.api != null;
      final theme = Theme.of(context);
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 840),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (session.error case final String error)
                    Semantics(
                      liveRegion: true,
                      child: Card(
                        color: theme.colorScheme.errorContainer,
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(
                            error,
                            style: TextStyle(
                              color: theme.colorScheme.onErrorContainer,
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (session.busy)
                    const LinearProgressIndicator(
                      semanticsLabel: 'Atualizando alertas',
                    ),
                  if (!connected)
                    _connectCard()
                  else ...[
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        TextButton.icon(
                          icon: const Icon(Icons.refresh),
                          label: const Text('Atualizar central'),
                          onPressed: session.busy
                              ? null
                              : () => session.update(),
                        ),
                        TextButton.icon(
                          icon: const Icon(Icons.logout),
                          label: const Text('Sair da sessão'),
                          onPressed: session.busy ? null : session.disconnect,
                        ),
                      ],
                    ),
                    _createCard(),
                    _Section(
                      title: 'Notificações no dispositivo',
                      children: [
                        if (!webPushSupported)
                          const Text(
                            'Notificações indisponíveis neste navegador. Os disparos aparecem no histórico.',
                          )
                        else if (session.pushKey == null)
                          const Text(
                            'O serviço não habilitou notificações. Os disparos aparecem no histórico.',
                          )
                        else if (session.pushEnabled) ...[
                          const Text('Notificações ativadas neste navegador.'),
                          TextButton(
                            onPressed: session.busy
                                ? null
                                : () => session.disablePush(
                                    currentAlertPushEndpoint,
                                    revokeAlertPush,
                                  ),
                            child: const Text('Desativar neste dispositivo'),
                          ),
                        ] else ...[
                          const Text(
                            'Ative para receber avisos mesmo com o painel fechado. Sair da sessão não pausa as regras nem revoga a permissão.',
                          ),
                          const SizedBox(height: 8),
                          OutlinedButton.icon(
                            onPressed: session.busy
                                ? null
                                : () => session.enablePush(requestAlertPush),
                            icon: const Icon(
                              Icons.notifications_active_outlined,
                            ),
                            label: const Text('Ativar notificações'),
                          ),
                          TextButton(
                            onPressed: session.busy
                                ? null
                                : () => session.disablePush(
                                    currentAlertPushEndpoint,
                                    revokeAlertPush,
                                  ),
                            child: const Text(
                              'Remover inscrição deste dispositivo',
                            ),
                          ),
                        ],
                      ],
                    ),
                    _Section(
                      title: 'Meus alertas',
                      children: session.alerts.isEmpty
                          ? [const Text('Nenhum alerta criado.')]
                          : session.alerts.map(_rule).toList(),
                    ),
                    _Section(
                      title: 'Histórico de disparos',
                      children: session.events.isEmpty
                          ? [const Text('Nenhum disparo registrado.')]
                          : session.events.map(_event).toList(),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      );
    },
  );
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.only(bottom: 12),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: Text(title, style: Theme.of(context).textTheme.titleLarge),
          ),
          const SizedBox(height: 8),
          ...children,
        ],
      ),
    ),
  );
}
