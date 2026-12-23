import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:elderly_seva/data/models/user_model.dart';
import 'package:elderly_seva/data/services/auth_api_service.dart';
import 'package:elderly_seva/features/admin/admin_dashboard_screen.dart';
import 'package:elderly_seva/features/auth/login_screen.dart';
import 'package:elderly_seva/features/caregiver/caregiver_dashboard_screen.dart';
import 'package:elderly_seva/features/senior/profile/senior_settings_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AuthApiService auth;

  setUp(() async {
    auth = AuthApiService();
    SharedPreferences.setMockInitialValues({});
    await auth.clearSession();
    auth.setHttpClient(null);
  });

  tearDown(() async {
    await auth.clearSession();
    auth.setHttpClient(null);
  });

  test('UserRole and UserModel support senior, family, caregiver, admin', () {
    expect(
      UserModel.fromJson({'id': 's1', 'fullName': 'S', 'phoneNumber': '+911', 'role': 'senior'}).role,
      UserRole.senior,
    );
    expect(
      UserModel.fromJson({'id': 'f1', 'fullName': 'F', 'phoneNumber': '+912', 'role': 'family_member'}).role,
      UserRole.family,
    );
    expect(
      UserModel.fromJson({'id': 'c1', 'fullName': 'C', 'phoneNumber': '+913', 'role': 'caregiver'}).role,
      UserRole.caregiver,
    );

    final admin = UserModel.fromJson({
      'id': 'adm-1',
      'fullName': 'Ops Admin',
      'phoneNumber': '+919900001111',
      'role': 'admin',
      'isVerified': true,
    });
    expect(admin.role, UserRole.admin);
    expect(admin.fullName, 'Ops Admin');
  });

  testWidgets('CaregiverDashboardScreen renders live bookings and hides Switch Role', (tester) async {
    await auth.setSession(
      accessToken: 'cg-token',
      refreshToken: 'cg-refresh',
      user: UserModel.fromJson({
        'id': 'cg-user-1',
        'fullName': 'Meera Nurse',
        'phoneNumber': '+919800000001',
        'role': 'caregiver',
      }),
    );

    auth.setHttpClient(MockClient((req) async {
      if (req.url.path.endsWith('/caregivers/me')) {
        return http.Response(
          jsonEncode({
            'id': 'cg-prof-1',
            'full_name': 'Meera Nurse',
            'service_city': 'Jaipur',
            'verification_status': 'approved',
            'is_available_for_hire': true,
            'rating_average': 4.8,
            'total_reviews': 12,
          }),
          200,
        );
      }
      if (req.url.path.endsWith('/caregivers/me/availability')) {
        return http.Response(jsonEncode([]), 200);
      }
      if (req.url.path.endsWith('/caregivers/me/bookings')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'bookings': [
              {
                'id': 'bk-live-1',
                'senior_id': 'sp-1',
                'caregiver_id': 'cg-prof-1',
                'service_id': 'srv-1',
                'senior_name': 'Suresh Gupta',
                'senior_address': 'C-Scheme, Jaipur',
                'service_title': 'Post-Surgery Mobility Care',
                'status': 'confirmed',
                'total_amount': 600.0,
                'payment_status': 'pending',
                'start_datetime': DateTime.now().add(const Duration(hours: 2)).toIso8601String(),
                'end_datetime': DateTime.now().add(const Duration(hours: 4)).toIso8601String(),
              },
            ],
          }),
          200,
        );
      }
      return http.Response('{}', 200);
    }));

    await tester.pumpWidget(const MaterialApp(home: CaregiverDashboardScreen()));
    await tester.pumpAndSettle();

    expect(find.text('Caregiver Portal'), findsOneWidget);
    expect(find.text('Suresh Gupta'), findsOneWidget);
    expect(find.textContaining('Switch Role'), findsNothing);
  });

  testWidgets('AdminDashboardScreen renders live PostgreSQL overview counts and hides Switch Role', (tester) async {
    await auth.setSession(
      accessToken: 'adm-token',
      refreshToken: 'adm-refresh',
      user: UserModel.fromJson({
        'id': 'adm-1',
        'fullName': 'Platform Admin',
        'phoneNumber': '+919900009999',
        'role': 'admin',
      }),
    );

    auth.setHttpClient(MockClient((req) async {
      if (req.url.path.endsWith('/admin/overview')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'total_users': 42,
            'senior_citizens': 18,
            'family_members': 14,
            'verified_caregivers': 8,
            'pending_caregivers': 2,
            'active_sos_events': 0,
            'pending_bookings': 3,
            'total_bookings': 27,
            'open_disputes': 1,
            'active_subscriptions': 9,
            'captured_payments_count': 15,
          }),
          200,
        );
      }
      if (req.url.path.endsWith('/admin/caregivers/pending')) {
        return http.Response(jsonEncode([]), 200);
      }
      if (req.url.path.endsWith('/admin/disputes')) {
        return http.Response(jsonEncode({'data': []}), 200);
      }
      if (req.url.path.endsWith('/admin/sos-alerts')) {
        return http.Response(jsonEncode({'alerts': []}), 200);
      }
      if (req.url.path.endsWith('/admin/bookings')) {
        return http.Response(jsonEncode({'data': []}), 200);
      }
      if (req.url.path.endsWith('/admin/payments')) {
        return http.Response(jsonEncode({'data': []}), 200);
      }
      if (req.url.path.endsWith('/admin/users')) {
        return http.Response(jsonEncode({'users': []}), 200);
      }
      return http.Response('{}', 200);
    }));

    await tester.pumpWidget(const MaterialApp(home: AdminDashboardScreen()));
    await tester.pumpAndSettle();

    expect(find.text('Elderly Seva Admin Portal'), findsOneWidget);
    expect(find.text('42'), findsOneWidget);
    expect(find.textContaining('Switch Role'), findsNothing);
  });

  testWidgets('SeniorSettingsScreen and LoginScreen do not render evaluation role-switch shortcuts', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: SeniorSettingsScreen()));
    await tester.pump();
    expect(find.text('Switch Application Role'), findsNothing);
    expect(find.text('Family View'), findsNothing);
    expect(find.text('Caregiver View'), findsNothing);

    await tester.pumpWidget(const MaterialApp(home: LoginScreen()));
    await tester.pump();
    expect(find.text('Instant Dashboard Previews'), findsNothing);
  });
}
