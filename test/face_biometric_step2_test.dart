import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:elderly_seva/data/models/user_model.dart';
import 'package:elderly_seva/data/services/auth_api_service.dart';
import 'package:elderly_seva/features/auth/face_biometric_screen.dart';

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

  test('recordConsent sends Bearer token and consentType payload', () async {
    String? seenAuth;
    Map<String, dynamic>? seenBody;

    authService.testHttpClient = MockClient((request) async {
      seenAuth = request.headers['Authorization'];
      seenBody = jsonDecode(request.body) as Map<String, dynamic>;
      return http.Response(
        jsonEncode({
          'status': 'success',
          'data': {'consentType': 'biometric_face', 'isGranted': true},
        }),
        201,
      );
    });

    await authService.recordConsent(
      consentType: 'biometric_face',
      isGranted: true,
      token: 'enroll-jwt-token',
    );

    expect(seenAuth, equals('Bearer enroll-jwt-token'));
    expect(seenBody?['consentType'], equals('biometric_face'));
    expect(seenBody?['isGranted'], isTrue);
  });

  test('enrollSeniorFace sends multipart upload with Bearer token and returns modelVersion', () async {
    String? seenAuth;
    String? seenPath;

    authService.testHttpClient = MockClient((request) async {
      seenAuth = request.headers['Authorization'];
      seenPath = request.url.path;
      return http.Response(
        jsonEncode({
          'status': 'success',
          'data': {'modelVersion': 'sface_2021dec'},
        }),
        200,
      );
    });

    final result = await authService.enrollSeniorFace(
      token: 'senior-token-123',
      imageBytes: [1, 2, 3, 4],
      filename: 'face_enroll.jpg',
    );

    expect(seenPath, endsWith('/auth/face/enroll'));
    expect(seenAuth, equals('Bearer senior-token-123'));
    final data = result['data'] as Map<String, dynamic>;
    expect(data['modelVersion'], equals('sface_2021dec'));
  });

  test('verifySeniorFace saves session on 200 and throws Exception on 401 mismatch', () async {
    authService.testHttpClient = MockClient((request) async {
      return http.Response(
        jsonEncode({
          'status': 'error',
          'message': 'Face did not match enrolled profile',
        }),
        401,
      );
    });

    await expectLater(
      () => authService.verifySeniorFace(
        identifier: '+919876543210',
        imageBytes: [9, 8, 7],
      ),
      throwsException,
    );
    expect(authService.isAuthenticated, isFalse);

    authService.testHttpClient = MockClient((request) async {
      return http.Response(
        jsonEncode({
          'status': 'success',
          'data': {
            'access_token': 'bio-access-1',
            'refresh_token': 'bio-refresh-1',
            'user': {
              'id': 'sr-1',
              'fullName': 'Kailash Senior',
              'phoneNumber': '+919876543210',
              'role': 'senior',
            },
          },
        }),
        200,
      );
    });

    final user = await authService.verifySeniorFace(
      identifier: '+919876543210',
      imageBytes: [1, 2, 3],
    );

    expect(user.role, equals(UserRole.senior));
    expect(user.fullName, equals('Kailash Senior'));
    expect(authService.isAuthenticated, isTrue);
    expect(authService.accessToken, equals('bio-access-1'));
  });

  test('reEnrollSeniorFace handles 401 invalid password and 200 success', () async {
    authService.testHttpClient = MockClient((request) async {
      return http.Response(
        jsonEncode({'status': 'error', 'message': 'Invalid password'}),
        401,
      );
    });

    await expectLater(
      () => authService.reEnrollSeniorFace(
        identifier: 'senior@example.com',
        password: 'wrong-password',
        imageBytes: [1, 2, 3],
      ),
      throwsException,
    );

    authService.testHttpClient = MockClient((request) async {
      return http.Response(
        jsonEncode({
          'status': 'success',
          'data': {
            'access_token': 'reenroll-access-1',
            'refresh_token': 'reenroll-refresh-1',
            'modelVersion': 'sface_2021dec',
            'user': {
              'id': 'sr-1',
              'fullName': 'Kailash Senior',
              'email': 'senior@example.com',
              'role': 'senior',
            },
          },
        }),
        200,
      );
    });

    final user = await authService.reEnrollSeniorFace(
      identifier: 'senior@example.com',
      password: 'CorrectPassword123!',
      imageBytes: [1, 2, 3],
    );
    expect(user.role, equals(UserRole.senior));
    expect(user.fullName, equals('Kailash Senior'));
    expect(authService.isAuthenticated, isTrue);
    expect(authService.accessToken, equals('reenroll-access-1'));
  });

  testWidgets('FaceBiometricScreen enroll mode shows biometric consent checkbox', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: FaceBiometricScreen(
          mode: FaceScreenMode.enroll,
          identifier: '+919876543210',
          tempAccessToken: 'temp-token',
          fullName: 'Kailash Senior',
        ),
      ),
    );

    expect(find.byType(Checkbox), findsOneWidget);
    expect(find.textContaining('consent'), findsWidgets);
  });

  testWidgets('FaceBiometricScreen verify mode opens password re-enroll dialog', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: FaceBiometricScreen(
          mode: FaceScreenMode.verify,
          identifier: '+919876543210',
        ),
      ),
    );

    final reEnrollButton = find.text('Face not matching? Update / Re-enroll Face');
    expect(reEnrollButton, findsOneWidget);

    await tester.ensureVisible(reEnrollButton);
    await tester.tap(reEnrollButton);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('Save & Sign In'), findsOneWidget);
  });
}
