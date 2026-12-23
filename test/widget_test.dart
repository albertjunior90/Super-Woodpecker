import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:super_woodpecker/main.dart';

void main() {
  testWidgets('SuperWoodpeckerApp renders onboarding screen', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const SuperWoodpeckerApp());
    await tester.pumpAndSettle();

    expect(find.text('Super Woodpecker'), findsOneWidget);
    expect(find.text('Conecta Lichess y Chess.com'), findsOneWidget);
  });
}
