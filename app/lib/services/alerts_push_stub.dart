import 'alerts_service.dart';

bool get webPushSupported => false;
Future<Map<String, Object?>> requestAlertPush(String key) async {
  throw const AlertApiError('Notificações não disponíveis neste dispositivo.');
}

Future<String?> currentAlertPushEndpoint() async => null;
Future<void> revokeAlertPush() async {}
