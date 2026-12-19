import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:elderly_seva/core/utils/auth_navigation_helper.dart';
import 'package:elderly_seva/core/widgets/custom_button.dart';
import 'package:elderly_seva/data/models/user_model.dart';
import 'package:elderly_seva/data/services/auth_api_service.dart';
import 'package:elderly_seva/features/auth/login_screen.dart';
import 'package:elderly_seva/features/auth/registration_screen.dart';
import 'package:elderly_seva/features/caregiver/caregiver_dashboard_screen.dart';
import 'package:elderly_seva/features/family/family_dashboard_screen.dart';
import 'package:elderly_seva/features/welcome/welcome_screen.dart';
import 'package:elderly_seva/main_family.dart';

void main() {
  late AuthApiService authService;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    authService = AuthApiService();
    authService.testHttpClient = null;
    await authService.clearSession();
  });

  tearDown(() async {
    authService.testHttpClient = null;
    await authService.clearSession();
  });

  test('SharedPreferences setSession, restoreSession, and clearSession lifecycle', () async {
    const user = UserModel(
      id: 'usr-123',
      fullName: 'Kailash Chand',
      email: 'kailash@example.com',
      phoneNumber: '+919876543210',
      role: UserRole.senior,
    );

    await authService.setSession(
      accessToken: 'access-1',
      refreshToken: 'refresh-1',
      user: user,
    );
    expect(authService.isAuthenticated, isTrue);

    // Clear in-memory references via fresh fields check through restoreSession
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('elderly_access_token'), 'access-1');
    expect(prefs.getString('elderly_refresh_token'), 'refresh-1');
    expect(prefs.getString('elderly_user_profile'), contains('Kailash Chand'));

    authService.testHttpClient = MockClient((req) async {
      if (req.url.path.endsWith('/auth/me')) {
        return http.Response.bytes(
          utf8.encode(jsonEncode({'success': true, 'data': user.toJson()})),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      return http.Response('{}', 404);
    });
    final restored = await authService.restoreSession();
    expect(restored, isTrue);
    expect(authService.currentUser?.fullName, 'Kailash Chand');

    await authService.clearSession();
    expect(authService.isAuthenticated, isFalse);
    expect(await authService.restoreSession(), isFalse);
  });

  test('registerSenior sends dateOfBirth and emergencyNotes without age', () async {
    Map<String, dynamic>? capturedBody;
    authService.testHttpClient = MockClient((request) async {
      expect(request.url.path, endsWith('/auth/register/senior'));
      capturedBody = jsonDecode(request.body) as Map<String, dynamic>;
      return http.Response(
        jsonEncode({
          'success': true,
          'message': 'Senior citizen registered successfully',
          'data': {'userId': 'u1', 'seniorProfileId': 'sp1', 'role': 'senior'}
        }),
        201,
      );
    });

    await authService.registerSenior(
      fullName: 'Ramesh Sharma',
      phoneNumber: '+919811223344',
      password: 'Password123!',
      dateOfBirth: '1951-07-15',
      emergencyNotes: 'Diabetic, carries inhaler',
    );

    expect(capturedBody, isNotNull);
    expect(capturedBody!['dateOfBirth'], '1951-07-15');
    expect(capturedBody!['emergencyNotes'], 'Diabetic, carries inhaler');
    expect(capturedBody!.containsKey('age'), isFalse);
  });

  test('loginPassword sends platform and refreshAccessToken renews tokens', () async {
    final calls = <Map<String, dynamic>>[];
    authService.testHttpClient = MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      calls.add({'path': request.url.path, 'body': body});

      if (request.url.path.endsWith('/auth/login')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'message': 'Login successful',
            'data': {
              'access_token': 'acc-initial',
              'refresh_token': 'ref-initial',
              'user': {
                'id': 'u-fam-1',
                'fullName': 'Meera Sharma',
                'email': 'meera@example.com',
                'phoneNumber': '+919800112233',
                'role': 'family',
              }
            }
          }),
          200,
        );
      }

      if (request.url.path.endsWith('/auth/refresh')) {
        expect(body['refreshToken'], 'ref-initial');
        expect(body['platform'], AuthApiService.currentPlatform);
        return http.Response(
          jsonEncode({
            'success': true,
            'message': 'Token refreshed successfully',
            'data': {
              'access_token': 'acc-renewed',
              'refresh_token': 'ref-renewed',
              'user': {
                'id': 'u-fam-1',
                'fullName': 'Meera Sharma',
                'email': 'meera@example.com',
                'phoneNumber': '+919800112233',
                'role': 'family',
              }
            }
          }),
          200,
        );
      }

      return http.Response('{}', 404);
    });

    final user = await authService.loginPassword(
      identifier: '+919800112233',
      password: 'Password123!',
      role: UserRole.family,
    );
    expect(user.fullName, 'Meera Sharma');
    expect(calls.first['body']['platform'], AuthApiService.currentPlatform);

    final refreshed = await authService.refreshAccessToken();
    expect(refreshed, isTrue);
    expect(authService.accessToken, 'acc-renewed');
    expect(authService.refreshToken, 'ref-renewed');

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('elderly_access_token'), 'acc-renewed');
    expect(prefs.getString('elderly_refresh_token'), 'ref-renewed');
  });

  test('refreshAccessToken clears session on 401 revoked token', () async {
    await authService.setSession(
      accessToken: 'old-acc',
      refreshToken: 'revoked-ref',
      user: const UserModel(
        id: 'u1',
        fullName: 'Test User',
        email: 't@example.com',
        phoneNumber: '+919800000001',
        role: UserRole.family,
      ),
    );

    authService.testHttpClient = MockClient((_) async {
      return http.Response(
        jsonEncode({'detail': 'Refresh token is invalid, expired, or has already been revoked'}),
        401,
      );
    });

    final ok = await authService.refreshAccessToken();
    expect(ok, isFalse);
    expect(authService.isAuthenticated, isFalse);
    expect(await authService.restoreSession(), isFalse);
  });

  testWidgets('LoginScreen displays email fallback for saved session without phone', (tester) async {
    await authService.setSession(
      accessToken: 'acc-1',
      refreshToken: 'ref-1',
      user: const UserModel(
        id: 'u-email-only',
        fullName: 'Email Only User',
        email: 'emailonly@example.com',
        phoneNumber: '',
        role: UserRole.family,
      ),
    );
    authService.testHttpClient = MockClient((req) async {
      if (req.url.path.endsWith('/auth/me')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'id': 'u-email-only',
              'fullName': 'Email Only User',
              'email': 'emailonly@example.com',
              'phoneNumber': '',
              'role': 'family',
            }
          }),
          200,
        );
      }
      return http.Response('{}', 404);
    });

    await tester.pumpWidget(
      const MaterialApp(
        home: LoginScreen(initialRole: UserRole.family),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Saved Session: Email Only User'), findsOneWidget);
    expect(find.text('emailonly@example.com (FAMILY)'), findsOneWidget);
  });

  testWidgets('RegistrationScreen shows Date of Birth and Emergency Notes for Senior role', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: RegistrationScreen(initialRole: UserRole.senior),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Date of Birth'), findsOneWidget);
    expect(find.text('Emergency Notes (Optional)'), findsOneWidget);
    expect(find.text('Age'), findsNothing);
  });

  test('logout revokes backend refresh token and clears SharedPreferences', () async {
    await authService.setSession(
      accessToken: 'acc-logout-1',
      refreshToken: 'ref-logout-1',
      user: const UserModel(
        id: 'u-out',
        fullName: 'Logout User',
        email: 'out@example.com',
        phoneNumber: '+919800000099',
        role: UserRole.senior,
      ),
    );

    bool logoutEndpointCalled = false;
    authService.testHttpClient = MockClient((request) async {
      if (request.url.path.endsWith('/auth/logout')) {
        logoutEndpointCalled = true;
        expect(request.headers['Authorization'], 'Bearer acc-logout-1');
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['refreshToken'], 'ref-logout-1');
        return http.Response(jsonEncode({'success': true, 'message': 'Logged out successfully'}), 200);
      }
      return http.Response('{}', 404);
    });

    await authService.logout();
    expect(logoutEndpointCalled, isTrue);
    expect(authService.isAuthenticated, isFalse);
    expect(await authService.restoreSession(), isFalse);
  });

  testWidgets('AuthRouteGuard blocks unauthenticated access to protected routes', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: AuthRouteGuard(
          allowedRoles: const [UserRole.senior],
          loginHintRole: UserRole.senior,
          childBuilder: (_) => const Text('Protected Senior Content'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Protected Senior Content'), findsNothing);
    expect(find.text('Sign In'), findsOneWidget);
  });

  testWidgets('AuthRouteGuard rejects mismatched role with Access Denied', (tester) async {
    await authService.setSession(
      accessToken: 'acc-fam',
      refreshToken: 'ref-fam',
      user: const UserModel(
        id: 'u-fam',
        fullName: 'Family User',
        email: 'fam@example.com',
        phoneNumber: '+919800000055',
        role: UserRole.family,
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: AuthRouteGuard(
          allowedRoles: const [UserRole.senior, UserRole.admin],
          loginHintRole: UserRole.senior,
          childBuilder: (_) => const Text('Protected Senior Content'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Protected Senior Content'), findsNothing);
    expect(find.text('Access Denied'), findsOneWidget);
    expect(find.text('Go to My Dashboard'), findsOneWidget);
  });

  testWidgets('WelcomeScreen clears revoked session on startup and shows Get Started', (tester) async {
    SharedPreferences.setMockInitialValues({
      'elderly_access_token': 'stale-acc',
      'elderly_refresh_token': 'revoked-ref',
      'elderly_user_profile': jsonEncode({
        'id': 'u-stale',
        'fullName': 'Stale User',
        'email': 'stale@example.com',
        'phoneNumber': '+919800000077',
        'role': 'senior',
      }),
    });

    authService.testHttpClient = MockClient((request) async {
      if (request.url.path.endsWith('/auth/refresh')) {
        return http.Response(jsonEncode({'detail': 'Revoked'}), 401);
      }
      return http.Response('{}', 404);
    });

    await tester.pumpWidget(const MaterialApp(home: WelcomeScreen()));
    await tester.pumpAndSettle();

    expect(find.text('Get Started'), findsOneWidget);
    expect(authService.isAuthenticated, isFalse);
  });

  testWidgets('WelcomeScreen restores and renews valid session on startup', (tester) async {
    SharedPreferences.setMockInitialValues({
      'elderly_access_token': 'old-acc',
      'elderly_refresh_token': 'valid-ref',
      'elderly_user_profile': jsonEncode({
        'id': 'u-valid',
        'fullName': 'Valid Senior',
        'email': 'valid@example.com',
        'phoneNumber': '+919800000088',
        'role': 'senior',
      }),
    });

    authService.testHttpClient = MockClient((request) async {
      if (request.url.path.endsWith('/auth/refresh')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'access_token': 'new-acc',
              'refresh_token': 'new-ref',
              'user': {
                'id': 'u-valid',
                'fullName': 'Valid Senior',
                'email': 'valid@example.com',
                'phoneNumber': '+919800000088',
                'role': 'senior',
              }
            }
          }),
          200,
        );
      }
      return http.Response('{}', 404);
    });

    await tester.pumpWidget(const MaterialApp(home: WelcomeScreen()));
    await tester.pumpAndSettle();

    expect(authService.accessToken, 'new-acc');
    expect(authService.refreshToken, 'new-ref');
    expect(find.text('Unlock as Valid Senior'), findsOneWidget);
  });

  testWidgets('LoginScreen does not expose unauthenticated Instant Dashboard Previews', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: LoginScreen()));
    await tester.pumpAndSettle();

    expect(find.text('Instant Dashboard Previews'), findsNothing);
  });

  testWidgets('navigateToProtectedDashboard blocks unauthenticated and cross-role access', (tester) async {
    late BuildContext capturedContext;
    await tester.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        home: Scaffold(
          body: Builder(
            builder: (ctx) {
              capturedContext = ctx;
              return const Text('Host');
            },
          ),
        ),
      ),
    );

    // 1. Unauthenticated blocked and redirected to LoginScreen
    final unauthAllowed = await navigateToProtectedDashboard(
      capturedContext,
      targetRole: UserRole.family,
    );
    expect(unauthAllowed, isFalse);
    await tester.pumpAndSettle();
    expect(find.text('Sign In'), findsOneWidget);

    // 2. Authenticated senior blocked from caregiver dashboard & persona switch
    await authService.setSession(
      accessToken: 'acc-sn',
      refreshToken: 'ref-sn',
      user: const UserModel(
        id: 'u-sn',
        fullName: 'Senior User',
        email: 'sn@example.com',
        phoneNumber: '+919800000011',
        role: UserRole.senior,
      ),
    );
    expect(canSwitchPersona(), isFalse);

    await tester.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        home: Scaffold(
          body: Builder(
            key: const ValueKey('cross-role-host'),
            builder: (ctx) {
              capturedContext = ctx;
              return const Text('Host2');
            },
          ),
        ),
      ),
    );
    await tester.pump();
    final crossRoleAllowed = await navigateToProtectedDashboard(
      capturedContext,
      targetRole: UserRole.caregiver,
      isPersonaSwitch: true,
    );
    expect(crossRoleAllowed, isFalse);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('Access denied: senior account'), findsOneWidget);
  });

  testWidgets('Persona switcher UI hidden for regular roles and visible only for admin', (tester) async {
    expect(canSwitchPersona(), isFalse);

    for (final role in [UserRole.senior, UserRole.family, UserRole.caregiver]) {
      await authService.setSession(
        accessToken: 'acc-${role.name}',
        refreshToken: 'ref-${role.name}',
        user: UserModel(
          id: 'u-${role.name}',
          fullName: 'Regular ${role.name}',
          email: '${role.name}@example.com',
          phoneNumber: '+919800000012',
          role: role,
        ),
      );
      expect(canSwitchPersona(), isFalse);
    }

    await authService.setSession(
      accessToken: 'acc-cg',
      refreshToken: 'ref-cg',
      user: const UserModel(
        id: 'u-cg',
        fullName: 'Caregiver User',
        email: 'cg@example.com',
        phoneNumber: '+919800000013',
        role: UserRole.caregiver,
      ),
    );
    await tester.pumpWidget(const MaterialApp(home: CaregiverDashboardScreen()));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Switch Role'), findsNothing);

    await authService.setSession(
      accessToken: 'acc-fam',
      refreshToken: 'ref-fam',
      user: const UserModel(
        id: 'u-fam',
        fullName: 'Family User',
        email: 'fam@example.com',
        phoneNumber: '+919800000014',
        role: UserRole.family,
      ),
    );
    await tester.pumpWidget(const MaterialApp(home: FamilyDashboardScreen()));
    await tester.pump();
    expect(find.byTooltip('Switch Role'), findsNothing);

    // Admin sees persona switch controls
    await authService.setSession(
      accessToken: 'acc-adm',
      refreshToken: 'ref-adm',
      user: const UserModel(
        id: 'u-adm',
        fullName: 'Admin User',
        email: 'adm@example.com',
        phoneNumber: '+919800000000',
        role: UserRole.admin,
      ),
    );
    expect(canSwitchPersona(), isTrue);

    await tester.pumpWidget(const MaterialApp(home: CaregiverDashboardScreen()));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Switch Role'), findsOneWidget);
  });

  testWidgets('RegistrationScreen does not enter Local Demo Mode when backend is unreachable', (tester) async {
    authService.testHttpClient = MockClient((_) async {
      throw const SocketException('Connection refused');
    });

    await tester.pumpWidget(
      const MaterialApp(home: RegistrationScreen(initialRole: UserRole.family)),
    );
    await tester.pumpAndSettle();

    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'Offline Family');
    await tester.enterText(fields.at(1), '+919876500011');
    await tester.enterText(fields.at(2), 'offline.fam@example.com');
    await tester.enterText(fields.at(4), 'Password123!');
    await tester.enterText(fields.at(5), 'Password123!');

    final submitBtn = find.widgetWithText(CustomButton, 'Create Account');
    await tester.ensureVisible(submitBtn);
    await tester.tap(submitBtn);
    await tester.pumpAndSettle();

    expect(find.textContaining('Unable to reach Elderly Seva server'), findsOneWidget);
    expect(find.text('Join Elderly Seva'), findsOneWidget);
    expect(authService.isAuthenticated, isFalse);
  });

  testWidgets('FamilyOnlyApp blocks unauthenticated access and enforces family role', (tester) async {
    // 1. Unauthenticated -> LoginScreen
    await tester.pumpWidget(const FamilyOnlyApp());
    await tester.pumpAndSettle();
    expect(find.text('Sign In'), findsOneWidget);

    // 2. Wrong role (senior) -> Access Denied
    await authService.setSession(
      accessToken: 'acc-sn-famapp',
      refreshToken: 'ref-sn-famapp',
      user: const UserModel(
        id: 'u-sn-2',
        fullName: 'Senior Only',
        email: 'sn2@example.com',
        phoneNumber: '+919800000022',
        role: UserRole.senior,
      ),
    );
    await tester.pumpWidget(const FamilyOnlyApp());
    await tester.pumpAndSettle();
    expect(find.text('Access Denied'), findsOneWidget);
  });
}
