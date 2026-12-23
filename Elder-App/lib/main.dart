import 'package:flutter/material.dart';
import 'core/theme/app_theme.dart';
import 'core/utils/auth_navigation_helper.dart';
import 'data/models/user_model.dart';
import 'data/services/notification_service.dart';
import 'features/welcome/welcome_screen.dart';
import 'features/auth/login_screen.dart';
import 'features/auth/registration_screen.dart';
import 'features/admin/admin_dashboard_screen.dart';
import 'features/senior/senior_dashboard_screen.dart';
import 'features/senior/medicines/medicines_screen.dart';
import 'features/senior/doctor/doctor_consultation_screen.dart';
import 'features/senior/caregiver_booking/book_caregiver_screen.dart';
import 'features/senior/hospitals/nearby_hospitals_screen.dart';
import 'features/senior/assistant/ai_assistant_screen.dart';
import 'features/senior/profile/senior_settings_screen.dart';
import 'features/senior/subscriptions/subscription_plans_screen.dart';
import 'features/senior/subscriptions/subscription_management_screen.dart';
import 'features/senior/health_records/health_records_screen.dart';
import 'features/family/family_dashboard_screen.dart';
import 'features/caregiver/caregiver_dashboard_screen.dart';
import 'features/doctor/doctor_dashboard_screen.dart';
import 'features/notifications/notifications_activity_screen.dart';
import 'features/emergency/emergency_sos_screen.dart';

export 'core/utils/auth_navigation_helper.dart' show AuthRouteGuard;

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await NotificationService().init();
  runApp(const ElderlySevaApp());
}

class ElderlySevaApp extends StatelessWidget {
  const ElderlySevaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Elderly Seva',
      theme: AppTheme.lightTheme,
      initialRoute: '/',
      onGenerateRoute: _onGenerateRoute,
    );
  }
}

class _ProtectedRouteSpec {
  final WidgetBuilder builder;
  final List<UserRole> allowedRoles;
  final UserRole loginHintRole;

  const _ProtectedRouteSpec({
    required this.builder,
    required this.allowedRoles,
    required this.loginHintRole,
  });
}

final Map<String, _ProtectedRouteSpec> _protectedRoutes = {
  '/senior-dashboard': _ProtectedRouteSpec(
    builder: (_) => const SeniorDashboardScreen(),
    allowedRoles: const [UserRole.senior, UserRole.admin],
    loginHintRole: UserRole.senior,
  ),
  '/family-dashboard': _ProtectedRouteSpec(
    builder: (_) => const FamilyDashboardScreen(),
    allowedRoles: const [UserRole.family, UserRole.admin],
    loginHintRole: UserRole.family,
  ),
  '/caregiver-dashboard': _ProtectedRouteSpec(
    builder: (_) => const CaregiverDashboardScreen(),
    allowedRoles: const [UserRole.caregiver, UserRole.admin],
    loginHintRole: UserRole.caregiver,
  ),
  '/doctor-dashboard': _ProtectedRouteSpec(
    builder: (_) => const DoctorDashboardScreen(),
    allowedRoles: const [UserRole.doctor, UserRole.admin],
    loginHintRole: UserRole.doctor,
  ),
  '/admin-dashboard': _ProtectedRouteSpec(
    builder: (_) => const AdminDashboardScreen(),
    allowedRoles: const [UserRole.admin],
    loginHintRole: UserRole.admin,
  ),
  '/health-records': _ProtectedRouteSpec(
    builder: (_) => const HealthRecordsScreen(),
    allowedRoles: const [UserRole.senior, UserRole.family, UserRole.admin],
    loginHintRole: UserRole.senior,
  ),
  '/notifications': _ProtectedRouteSpec(
    builder: (_) => const NotificationsActivityScreen(),
    allowedRoles: const [UserRole.senior, UserRole.family, UserRole.caregiver, UserRole.doctor, UserRole.admin],
    loginHintRole: UserRole.senior,
  ),
  '/settings': _ProtectedRouteSpec(
    builder: (_) => const SeniorSettingsScreen(),
    allowedRoles: const [UserRole.senior, UserRole.admin],
    loginHintRole: UserRole.senior,
  ),
  '/emergency-sos': _ProtectedRouteSpec(
    builder: (_) => const EmergencySosScreen(),
    allowedRoles: const [UserRole.senior, UserRole.family, UserRole.admin],
    loginHintRole: UserRole.senior,
  ),
  '/medicines': _ProtectedRouteSpec(
    builder: (_) => const MedicinesScreen(),
    allowedRoles: const [UserRole.senior, UserRole.family, UserRole.admin],
    loginHintRole: UserRole.senior,
  ),
  '/doctor': _ProtectedRouteSpec(
    builder: (_) => const DoctorConsultationScreen(),
    allowedRoles: const [UserRole.senior, UserRole.family, UserRole.admin],
    loginHintRole: UserRole.senior,
  ),
  '/caregiver-booking': _ProtectedRouteSpec(
    builder: (_) => const BookCaregiverScreen(),
    allowedRoles: const [UserRole.senior, UserRole.family, UserRole.admin],
    loginHintRole: UserRole.senior,
  ),
  '/hospitals': _ProtectedRouteSpec(
    builder: (_) => const NearbyHospitalsScreen(),
    allowedRoles: const [UserRole.senior, UserRole.family, UserRole.admin],
    loginHintRole: UserRole.senior,
  ),
  '/ai-assistant': _ProtectedRouteSpec(
    builder: (_) => const AIAssistantScreen(),
    allowedRoles: const [UserRole.senior, UserRole.family, UserRole.admin],
    loginHintRole: UserRole.senior,
  ),
  '/subscriptions': _ProtectedRouteSpec(
    builder: (_) => const SubscriptionPlansScreen(),
    allowedRoles: const [UserRole.senior, UserRole.family, UserRole.admin],
    loginHintRole: UserRole.senior,
  ),
  '/subscription-management': _ProtectedRouteSpec(
    builder: (_) => const SubscriptionManagementScreen(),
    allowedRoles: const [UserRole.senior, UserRole.family, UserRole.admin],
    loginHintRole: UserRole.senior,
  ),
};

Route<dynamic> _onGenerateRoute(RouteSettings settings) {
  final name = settings.name ?? '/';
  switch (name) {
    case '/':
    case '/welcome':
      return MaterialPageRoute(settings: settings, builder: (_) => const WelcomeScreen());
    case '/login':
      return MaterialPageRoute(settings: settings, builder: (_) => const LoginScreen());
    case '/register':
      return MaterialPageRoute(settings: settings, builder: (_) => const RegistrationScreen());
  }

  final spec = _protectedRoutes[name];
  if (spec != null) {
    return MaterialPageRoute(
      settings: settings,
      builder: (_) => AuthRouteGuard(
        allowedRoles: spec.allowedRoles,
        loginHintRole: spec.loginHintRole,
        childBuilder: spec.builder,
      ),
    );
  }

  return MaterialPageRoute(settings: settings, builder: (_) => const WelcomeScreen());
}
