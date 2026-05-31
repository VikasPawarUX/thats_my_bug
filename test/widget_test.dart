import 'package:flutter_test/flutter_test.dart';
import 'package:thats_my_bug/main.dart';

void main() {
  testWidgets('game app launches', (WidgetTester tester) async {
    await tester.pumpWidget(const ThatsMyBugApp());
    await tester.pump(const Duration(seconds: 2));
    await tester.tap(find.byType(GameHost));
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.byType(GameHost), findsOneWidget);
  });
}
