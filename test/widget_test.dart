import 'package:flutter_test/flutter_test.dart';
import 'package:uno_game/main.dart';

void main() {
  testWidgets('UnoGameApp smoke test', (WidgetTester tester) async {
    await tester.pumpWidget(const UnoGameApp());
    expect(find.text('UNO MASTER'), findsOneWidget);
    expect(find.text('SOLO PLAY (VS BOTS)'), findsOneWidget);
    expect(find.text('HOST LOCAL GAME'), findsOneWidget);
    expect(find.text('JOIN LOCAL GAME'), findsOneWidget);
  });
}
