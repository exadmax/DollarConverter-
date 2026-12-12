import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:investwatch/screens/alerts_screen.dart';

void main() {
  testWidgets('mostra o acesso do piloto e rejeita endereço não seguro', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: AlertsScreen(initialSymbol: 'JPY')),
      ),
    );
    expect(find.text('Conectar ao serviço'), findsOneWidget);
    await tester.enterText(
      find.byType(TextField).first,
      'http://not-local.example',
    );
    await tester.enterText(find.byType(TextField).last, 'token-de-teste');
    await tester.tap(find.text('Conectar'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Use HTTPS'), findsOneWidget);
    expect(find.text('token-de-teste'), findsNothing);
  });
}
