import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_app/main.dart';

void main() {
  testWidgets('Demo auth navigates to exercises and stats views', (
    tester,
  ) async {
    await tester.pumpWidget(const SmartRepCounterApp());

    expect(find.text('Demo mockup'), findsOneWidget);
    expect(find.text('Accedi (Demo)'), findsOneWidget);

    await tester.tap(find.text('Accedi (Demo)'));
    await tester.pumpAndSettle();

    expect(find.text('Trazioni'), findsOneWidget);
    expect(find.text('Piegamenti'), findsOneWidget);
    expect(find.text('Squat'), findsOneWidget);
    expect(find.text('Curl'), findsOneWidget);

    await tester.tap(find.text('Squat'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('Avvia acquisizione locale'), findsOneWidget);
    expect(find.text('Offline'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Stats & Profilo'));
    await tester.pumpAndSettle();

    expect(find.text('Performance / Attività'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('65 kg'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    expect(find.text('Profilo utente'), findsOneWidget);
    expect(find.text('175 cm'), findsOneWidget);
    expect(find.text('65 kg'), findsOneWidget);
  });
}
