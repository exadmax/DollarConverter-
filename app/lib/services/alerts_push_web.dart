import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'alerts_service.dart';

bool get webPushSupported =>
    globalContext.has('investwatchSupportsPush') &&
    globalContext.callMethod<JSBoolean>('investwatchSupportsPush'.toJS).toDart;

Future<Map<String, Object?>> requestAlertPush(String key) async {
  try {
    final result = await globalContext
        .callMethod<JSPromise<JSString>>('investwatchEnablePush'.toJS, key.toJS)
        .toDart;
    final data = jsonDecode(result.toDart) as Map<String, dynamic>;
    if (data['error'] case final String message) {
      throw AlertApiError(message);
    }
    return data;
  } on AlertApiError {
    rethrow;
  } catch (_) {
    throw const AlertApiError('Não foi possível ativar as notificações.');
  }
}

Future<String?> currentAlertPushEndpoint() async {
  try {
    final result = await globalContext
        .callMethod<JSPromise<JSString?>>('investwatchCurrentPushEndpoint'.toJS)
        .toDart;
    return result?.toDart;
  } catch (_) {
    throw const AlertApiError(
      'Não foi possível consultar a permissão de notificação.',
    );
  }
}

Future<void> revokeAlertPush() async {
  try {
    final result = await globalContext
        .callMethod<JSPromise<JSBoolean>>('investwatchRevokePush'.toJS)
        .toDart;
    if (result.toDart) return;
  } catch (_) {
    // Report the failure without exposing subscription details.
  }
  throw const AlertApiError(
    'Não foi possível revogar a inscrição neste navegador.',
  );
}
