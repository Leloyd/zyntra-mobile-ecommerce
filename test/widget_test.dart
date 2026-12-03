// This is a basic Flutter widget test.
//
// To perform an interaction with a widget in your test, use the WidgetTester
// utility in the flutter_test package. For example, you can send tap and scroll
// gestures. You can also use WidgetTester to find child widgets in the widget
// tree, read text, and verify that the values of widget properties are correct.

import 'package:flutter_test/flutter_test.dart';

import 'package:zyntra/main.dart';
import 'package:zyntra/supabase_config.dart';

void main() {
  testWidgets('Zyntra home page renders and auth links open', (WidgetTester tester) async {
    await tester.pumpWidget(const MyApp());

    expect(find.text('Welcome to Zyntra'), findsOneWidget);
    expect(find.text('Featured products'), findsOneWidget);

    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();

    expect(find.text('Sign In to Zyntra'), findsOneWidget);
    expect(
      find.text(ZyntraSupabaseConfig.missingConfigurationMessage),
      findsOneWidget,
    );

    await tester.tap(find.text('Sign up here.'));
    await tester.pumpAndSettle();

    expect(find.text('Create Your Account'), findsOneWidget);
    expect(find.text('Join thousands of tech enthusiasts'), findsOneWidget);
  });
}
