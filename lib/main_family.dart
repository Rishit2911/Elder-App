import 'package:flutter/material.dart';
import 'core/theme/app_theme.dart';
import 'core/utils/auth_navigation_helper.dart';
import 'data/models/user_model.dart';
import 'features/auth/login_screen.dart';
import 'features/auth/registration_screen.dart';
import 'features/family/family_dashboard_screen.dart';
import 'features/emergency/emergency_sos_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const FamilyOnlyApp());
}

class FamilyOnlyApp extends StatelessWidget {
  const FamilyOnlyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Elderly Seva - Family Member Portal',
      theme: AppTheme.lightTheme,
      home: AuthRouteGuard(
        allowedRoles: const [UserRole.family, UserRole.admin],
        loginHintRole: UserRole.family,
        childBuilder: (_) => const FamilyDashboardScreen(),
      ),
      onGenerateRoute: (settings) {
        switch (settings.name) {
          case '/login':
            return MaterialPageRoute(
              settings: settings,
              builder: (_) => const LoginScreen(initialRole: UserRole.family),
            );
          case '/register':
            return MaterialPageRoute(
              settings: settings,
              builder: (_) => const RegistrationScreen(initialRole: UserRole.family),
            );
          case '/emergency-sos':
            return MaterialPageRoute(
              settings: settings,
              builder: (_) => AuthRouteGuard(
                allowedRoles: const [UserRole.family, UserRole.senior, UserRole.admin],
                loginHintRole: UserRole.family,
                childBuilder: (_) => const EmergencySosScreen(),
              ),
            );
          case '/family-dashboard':
          default:
            return MaterialPageRoute(
              settings: settings,
              builder: (_) => AuthRouteGuard(
                allowedRoles: const [UserRole.family, UserRole.admin],
                loginHintRole: UserRole.family,
                childBuilder: (_) => const FamilyDashboardScreen(),
              ),
            );
        }
      },
    );
  }
}

