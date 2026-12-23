import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:elderly_seva/data/models/user_model.dart';
import 'package:elderly_seva/data/services/auth_api_service.dart';
import 'package:elderly_seva/data/services/health_api_service.dart';
import 'package:elderly_seva/features/family/family_dashboard_screen.dart';
import 'package:elderly_seva/features/senior/tabs/family_tab.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AuthApiService().setSession(
      accessToken: 'test-access-token',
      refreshToken: 'test-refresh-token',
      user: UserModel(
        id: 'u-family-1',
        fullName: 'Rishit Kumar',
        email: 'family@example.com',
        phoneNumber: '+919876543211',
        role: UserRole.family,
      ),
    );
  });

  tearDown(() {
    AuthApiService().setHttpClient(null);
  });

  testWidgets(
    'FamilyDashboardScreen Plan Visit lets user choose custom date/time without hardcoded presets and persists note',
    (tester) async {
      final api = HealthApiService();
      final savedNotes = <Map<String, dynamic>>[];
      Map<String, dynamic>? capturedPostBody;

      AuthApiService().setHttpClient(MockClient((req) async {
        final path = req.url.path;
        if (path.endsWith('/notes') && req.method == 'POST') {
          capturedPostBody = jsonDecode(req.body) as Map<String, dynamic>;
          final note = {
            'id': 'note-visit-1',
            'author_name': capturedPostBody!['author_name'],
            'author_role': 'Family',
            'content': capturedPostBody!['content'],
            'color_code': capturedPostBody!['color_code'],
            'is_pinned': capturedPostBody!['is_pinned'],
            'created_at': DateTime.now().toIso8601String(),
          };
          savedNotes.add(note);
          return http.Response(
            jsonEncode({'status': 'success', 'notifications_created': 1, 'note': note}),
            201,
          );
        }
        if (path.endsWith('/notes') && req.method == 'GET') {
          return http.Response(jsonEncode({'status': 'success', 'notes': savedNotes}), 200);
        }
        if (path.endsWith('/family/dashboard-overview')) {
          return http.Response(jsonEncode({'status': 'success', 'seniors': []}), 200);
        }
        return http.Response(jsonEncode({'status': 'success', 'links': [], 'photos': [], 'documents': []}), 200);
      }));

      await tester.pumpWidget(
        MaterialApp(
          home: FamilyDashboardScreen(apiService: api),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      final planVisitBtn = find.text('Plan Visit');
      await tester.ensureVisible(planVisitBtn);
      await tester.tap(planVisitBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Verify hardcoded sample copy is gone and interactive controls exist
      expect(find.textContaining('This Sunday, 04:00 PM - 06:30 PM'), findsNothing);
      expect(find.textContaining('Gujarati snacks'), findsNothing);
      expect(find.byKey(const Key('visit_date_picker_btn')), findsOneWidget);
      expect(find.byKey(const Key('visit_start_time_btn')), findsOneWidget);
      expect(find.byKey(const Key('visit_end_time_btn')), findsOneWidget);

      // Select Date from calendar dialog -> confirm
      await tester.tap(find.byKey(const Key('visit_date_picker_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.text('OK'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      // Enter custom visit note
      await tester.enterText(
        find.byKey(const Key('visit_notes_field')),
        'Bringing BP monitor and dinner',
      );
      await tester.pump();

      final saveBtn = find.text('Save & Notify Family');
      await tester.ensureVisible(saveBtn);
      await tester.tap(saveBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(capturedPostBody, isNotNull);
      expect(capturedPostBody!['event_type'], 'family_visit_planned');
      expect(capturedPostBody!['notify_family'], isTrue);
      expect(capturedPostBody!['is_pinned'], isTrue);
      expect(capturedPostBody!['visit_date'], isNotEmpty);
      expect(capturedPostBody!['start_time'], '16:00');
      expect(capturedPostBody!['end_time'], '18:00');
      expect(capturedPostBody!['content'].toString(), contains('Bringing BP monitor and dinner'));

      // Saved visit renders inside Family Visit Planning section
      expect(find.textContaining('Bringing BP monitor and dinner'), findsWidgets);
    },
  );

  testWidgets(
    'FamilyTab Plan Family Visit modal has interactive Date & Time pickers without Rajesh Sharma preset',
    (tester) async {
      final api = HealthApiService();
      AuthApiService().setHttpClient(MockClient((req) async {
        return http.Response(jsonEncode({'status': 'success', 'notes': [], 'photos': [], 'links': []}), 200);
      }));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FamilyTab(apiService: api),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final btn = find.text('Update');
      expect(btn, findsWidgets);
      await tester.ensureVisible(btn.first);
      await tester.tap(btn.first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('Plan Family Visit'), findsOneWidget);
      expect(find.textContaining('Rajesh Sharma'), findsNothing);
      expect(find.textContaining('This Sunday, 04:00 PM'), findsNothing);
      expect(find.textContaining('From '), findsOneWidget);
      expect(find.textContaining('To '), findsOneWidget);
    },
  );
}
