# Piloto de alertas do InvestWatch

A interface Flutter é estática. Os alertas são consultados e processados por um
serviço Python separado que reaproveita o cliente de câmbio de `core.py`.
Este é um piloto **de um usuário**, não uma API pública para cadastro de contas.
Use uma única instância do serviço com SQLite em volume persistente.

## Rodar

Com Python 3.12 (versão testada):

```bash
python -m venv .venv
source .venv/bin/activate
python -m pip install -r requirements.txt
export INVESTWATCH_ALERT_TOKEN="$(python -c 'import secrets; print(secrets.token_urlsafe(32))')"
export INVESTWATCH_ALERT_ORIGIN=https://exadmax.github.io
python alert_server.py --db /caminho/privado/investwatch-alerts.sqlite3
```

O banco e o token devem ficar fora do repositório. Por padrão, o servidor escuta
apenas em `127.0.0.1:8787`. Para testar uma interface executada localmente, substitua
a origem de exemplo pela origem exata do Flutter (incluindo porta, sem caminho).
Para conectar o GitHub Pages, coloque o serviço atrás de um proxy HTTPS com limite
de requisições e mantenha o token apenas no seu ambiente e na sessão do navegador.
Nunca embuta o token no build, no repositório ou no link do painel. Pare o serviço
para interromper as verificações; não há monitoramento com o serviço desligado.

Foi usado o par direto USD/BRL, EUR/BRL ou JPY/BRL da AwesomeAPI, com preço por uma
unidade da moeda. Se necessário, configure `INVESTWATCH_AWESOMEAPI_KEY` no serviço;
a chave vai apenas no cabeçalho da chamada HTTPS à AwesomeAPI.
O intervalo padrão é 60 s e a idade máxima da cotação é 900 s. Valores ilustrativos,
sem timestamp, antigos, futuros ou fora de ordem não alimentam a regra.

## Como a regra funciona

- A primeira cotação válida, inclusive depois de retomar uma regra pausada,
  só estabelece a referência. Chegar ao alvo de baixo para cima ou de cima para
  baixo conta como cruzamento. O alerta dispara uma vez e é encerrado.
- A hora no histórico é a da amostra do provedor, não a hora do disparo local.
  O serviço só observa amostras periódicas, então pode não ver um cruzamento
  e retorno entre consultas. Falha de provedor não gera eventos falsos.
- Quando há um valor em moeda estrangeira, o total em reais usa a cotação que
  disparou o alerta e é uma estimativa sem tarifas, impostos ou spread adicional.
- Apagar uma regra não apaga seu histórico. A API retorna os 200 eventos mais
  recentes. O banco é local e não é criptografado por este processo.

## Web Push opcional

Instale `python -m pip install -r requirements-alerts.txt`. Gere as chaves num
diretório privado com `vapid --gen` (não gere na raiz do repositório); use
`vapid --private-key private_key.pem --applicationServerKey` para obter a chave
pública. Configure as três variáveis:

- `INVESTWATCH_VAPID_PUBLIC_KEY`: chave pública no formato Application Server Key
  (base64url).
- `INVESTWATCH_VAPID_PRIVATE_KEY`: caminho absoluto do arquivo PEM privado.
- `INVESTWATCH_VAPID_SUBJECT`: URI de contato do operador, por exemplo `mailto:...`.

Ative as notificações no painel por dispositivo, em contexto seguro. O serviço
aceita endpoints HTTPS dos serviços de push allowlistados e não segue redirecionamentos.
Sem VAPID, a interface pode consultar o histórico, mas não recebe push. A entrega
é de melhor esforço, sem reenvio automático após falha de rede; o evento fica no
histórico mesmo que o push não chegue. O teste automatizado verifica cifragem sem
enviar para um dispositivo. A entrega real precisa de um piloto HTTPS com permissão
no navegador.

## API autenticada

Use `Authorization: Bearer <token>` e `Content-Type: application/json` nos envios
de JSON. IDs são inteiros, valores decimais são retornados como strings e horários
como ISO 8601 UTC.

| Rota | Operação |
| --- | --- |
| `GET /api/alerts` | Lista regras e estados (`active`, `paused`, `triggered`) |
| `POST /api/alerts` | Cria com `symbol`, `direction` (`above` ou `below`), `target` e `amount` opcional |
| `PATCH /api/alerts/{id}` | Altera `status` para `active` ou `paused` |
| `DELETE /api/alerts/{id}` | Apaga uma regra, preservando o histórico |
| `GET /api/events` | Lista eventos observados |
| `GET /api/push/key` | Lê a chave pública VAPID |
| `POST /api/push/subscribe` | Cadastra o JSON de `PushSubscription` |
| `DELETE /api/push/subscribe` | Remove a assinatura com JSON `{ "endpoint": "..." }` |
