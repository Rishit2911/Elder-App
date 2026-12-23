import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:elderly_seva/core/utils/auth_navigation_helper.dart';
import 'package:elderly_seva/data/models/user_model.dart';
import 'package:elderly_seva/data/services/api_service.dart';
import 'package:elderly_seva/data/services/auth_api_service.dart';
import 'package:elderly_seva/data/services/health_api_service.dart';
import 'package:elderly_seva/data/services/speech_service.dart';
import 'package:elderly_seva/features/auth/forgot_password_dialog.dart';
import 'package:elderly_seva/features/doctor/doctor_dashboard_screen.dart';
import 'package:elderly_seva/features/notifications/notifications_activity_screen.dart';
import 'package:elderly_seva/features/senior/assistant/ai_assistant_screen.dart';
import 'package:elderly_seva/features/senior/tabs/home_tab.dart';
import 'package:elderly_seva/features/senior/tabs/insights_tab.dart';
import 'package:elderly_seva/features/senior/tabs/reminders_tab.dart';

class _TestSpeechService implements SpeechService {
  @override
  Function()? onSpeakingStarted;

  @override
  Function()? onSpeakingCompleted;

  @override
  Function()? onListeningStopped;

  @override
  bool get isSpeaking => false;

  @override
  Future<bool> initialize() async => true;

  @override
  Future<void> speak(String text, {String? languageCode}) async {}

  @override
  Future<void> stopSpeaking() async {}

  @override
  Future<void> stopListening() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late AuthApiService authService;
  late ApiService apiService;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    authService = AuthApiService();
    apiService = ApiService();
    authService.testHttpClient = null;
    apiService.testHttpClient = null;
    await authService.clearSession();
  });

  tearDown(() async {
    authService.testHttpClient = null;
    apiService.testHttpClient = null;
    await authService.clearSession();
  });

  test('AuthApiService requestPasswordReset & confirmPasswordReset hit real backend endpoints', () async {
    final paths = <String>[];
    authService.testHttpClient = MockClient((req) async {
      paths.add('${req.method} ${req.url.path}');
      return http.Response(jsonEncode({'success': true, 'message': 'ok'}), 200);
    });

    final r1 = await authService.requestPasswordReset('senior@example.com');
    expect(r1['success'], isTrue);

    final r2 = await authService.confirmPasswordReset(
      emailOrPhone: 'senior@example.com',
      resetToken: '123456',
      newPassword: 'NewPassword123!',
    );
    expect(r2['success'], isTrue);
    expect(paths, [
      'POST /api/v1/auth/forgot-password',
      'POST /api/v1/auth/reset-password',
    ]);
  });

  test('ApiService cancelBooking & rescheduleBooking send valid payloads', () async {
    final calls = <Map<String, dynamic>>[];
    apiService.testHttpClient = MockClient((req) async {
      calls.add({
        'method': req.method,
        'path': req.url.path,
        'body': jsonDecode(req.body),
      });
      return http.Response(jsonEncode({'id': 'bk-1', 'status': 'requested'}), 200);
    });

    await apiService.cancelBooking('bk-1', reason: 'Schedule changed');
    await apiService.rescheduleBooking(
      bookingId: 'bk-1',
      newStartDatetime: '2026-12-10T10:00:00Z',
      newEndDatetime: '2026-12-10T12:00:00Z',
      reason: 'Doctor overlap',
    );

    expect(calls[0]['path'], endsWith('/bookings/bk-1/cancel'));
    expect(calls[0]['body']['reason'], 'Schedule changed');
    expect(calls[1]['path'], endsWith('/bookings/bk-1/reschedule'));
    expect(calls[1]['body']['new_start_datetime'], '2026-12-10T10:00:00Z');
  });

  testWidgets('ForgotPasswordDialog wires requestPasswordReset without mock labels', (tester) async {
    String? requestedIdentifier;
    authService.testHttpClient = MockClient((req) async {
      if (req.url.path.endsWith('/auth/forgot-password')) {
        requestedIdentifier = (jsonDecode(req.body) as Map<String, dynamic>)['emailOrPhone']?.toString();
      }
      return http.Response(jsonEncode({'success': true, 'message': 'ok'}), 200);
    });

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: ForgotPasswordDialog())),
    );
    expect(find.textContaining('[Backend:'), findsNothing);

    await tester.enterText(find.byType(TextField), 'dadaji@seniorcare.test');
    await tester.tap(find.text('Request Reset Code'));
    await tester.pumpAndSettle();

    expect(requestedIdentifier, 'dadaji@seniorcare.test');
    expect(find.text('Reset Code'), findsOneWidget);
    expect(find.text('New Password'), findsOneWidget);
  });

  testWidgets('Senior tabs show honest empty state rather than hardcoded fake clinical values', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: HomeTab())));
    expect(find.text('My Family (4 Members)'), findsNothing);
    expect(find.text('120/80'), findsNothing);

    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: InsightsTab())));
    expect(find.textContaining('120/80 mmHg'), findsNothing);
    expect(find.textContaining('Dr. Alok Sharma'), findsNothing);

    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: RemindersTab())));
    expect(find.textContaining('[Backend:'), findsNothing);
    expect(find.textContaining('No medicine reminders scheduled yet'), findsOneWidget);
  });

  testWidgets('Doctor role model and dashboardForRole route properly', (tester) async {
    final doc = UserModel.fromJson({
      'id': 'doc-1',
      'fullName': 'Dr. Anita Rao',
      'email': 'anita@clinic.test',
      'phoneNumber': '+919800001122',
      'role': 'doctor',
    });
    expect(doc.role, UserRole.doctor);
    expect(dashboardForRole(UserRole.doctor), isA<DoctorDashboardScreen>());
  });

  testWidgets('AIAssistantScreen renders action confirmation card and executes confirm decision', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    bool confirmedCalled = false;
    apiService.testHttpClient = MockClient((req) async {
      if (req.url.path.endsWith('/assistant/history')) {
        return http.Response(jsonEncode({'messages': []}), 200);
      }
      if (req.url.path.endsWith('/assistant/chat')) {
        return http.Response(
          jsonEncode({
            'conversation_id': 'c1',
            'senior_id': 's1',
            'response_text': 'Please confirm if you took Amlodipine.',
            'detected_language': 'en',
            'detected_intent': 'log_medicine_taken',
            'latency_ms': 10,
            'action_card': {
              'action_id': 'act-1',
              'action_name': 'log_medicine_taken',
              'confirmation_token': 'tok-1234567890abcdef',
              'title': 'Confirm Dose',
              'description': 'Confirm taking Amlodipine?',
              'confirm_label': 'Confirm Taken',
              'cancel_label': 'Cancel',
            },
          }),
          200,
        );
      }
      if (req.url.path.endsWith('/assistant/actions/act-1/confirm')) {
        final payload = jsonDecode(req.body) as Map<String, dynamic>;
        expect(payload['decision'], 'confirm');
        confirmedCalled = true;
        return http.Response(jsonEncode({'success': true, 'message': 'Medicine intake recorded cleanly.'}), 200);
      }
      return http.Response('{}', 200);
    });

    await tester.pumpWidget(
      MaterialApp(
        home: AIAssistantScreen(apiService: apiService, speechService: _TestSpeechService()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    await tester.enterText(find.byType(TextField), 'I took Amlodipine');
    await tester.tap(find.byIcon(Icons.send_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(find.text('Confirm Dose'), findsOneWidget);
    final confirmBtn = find.widgetWithText(ElevatedButton, 'Confirm Taken');
    await tester.ensureVisible(confirmBtn);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(confirmBtn);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(confirmedCalled, isTrue);
    expect(find.text('Medicine intake recorded cleanly.'), findsOneWidget);
  });

  testWidgets('NotificationsActivityScreen renders notifications and activity tabs cleanly', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: NotificationsActivityScreen()));
    await tester.pumpAndSettle();

    expect(find.text('Notifications & Activity'), findsOneWidget);
    expect(find.text('Notifications'), findsOneWidget);
    expect(find.text('Activity Feed'), findsOneWidget);
  });

  test('HealthApiService refreshes expired token on 401 and MedicineModel parses is_skipped_today', () async {
    SharedPreferences.setMockInitialValues({});
    final auth = AuthApiService();
    await auth.setSession(
      accessToken: 'expired-tok',
      refreshToken: 'valid-refresh',
      user: UserModel(
        id: 'u1',
        fullName: 'Senior One',
        email: 's@example.com',
        phoneNumber: '+919999999999',
        role: UserRole.senior,
      ),
    );

    int medsCalls = 0;
    auth.setHttpClient(
      MockClient((req) async {
        if (req.url.path.endsWith('/auth/refresh')) {
          return http.Response(
            jsonEncode({
              'data': {'access_token': 'fresh-tok', 'refresh_token': 'new-refresh'},
            }),
            200,
          );
        }
        if (req.url.path.endsWith('/healthcare/seniors/me/medicines')) {
          medsCalls++;
          if (medsCalls == 1) {
            return http.Response(jsonEncode({'detail': 'Expired'}), 401);
          }
          return http.Response(
            jsonEncode({
              'medicines': [
                {
                  'id': 'm1',
                  'name': 'Metformin',
                  'dosage_strength': '500mg',
                  'is_taken_today': false,
                  'is_skipped_today': true,
                }
              ],
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      }),
    );

    final meds = await HealthApiService().fetchMedicines();
    expect(medsCalls, 2);
    expect(meds.length, 1);
    expect(meds.first.name, 'Metformin');
    expect(meds.first.isSkippedToday, isTrue);

    auth.setHttpClient(http.Client());
  });
}
