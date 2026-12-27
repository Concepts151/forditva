import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forditva/main.dart';
import 'package:forditva/services/ai_consent.dart';
import 'package:forditva/welcome_page.dart';
import 'package:forditva/widgets/splash_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('a new install starts with the splash, then the welcome page', (
    t,
  ) async {
    SharedPreferences.setMockInitialValues({});
    AiConsent.granted.value = null;
    await t.binding.setSurfaceSize(const Size(400, 900));
    addTearDown(() => t.binding.setSurfaceSize(null));

    await t.pumpWidget(const MyApp());
    expect(find.byType(SplashScreen), findsOneWidget);

    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    expect(find.byType(WelcomePage), findsOneWidget);
  });
}
