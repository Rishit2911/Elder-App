import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:elderly_seva/data/models/user_model.dart';
import 'package:elderly_seva/data/services/auth_api_service.dart';
import 'package:elderly_seva/features/senior/medicines/medicines_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AuthApiService().setSession(
      accessToken: 'test-access-token',
      refreshToken: 'test-refresh-token',
      user: UserModel(
        id: 'u-senior-1',
        fullName: 'Senior Tester',
        email: 'senior@example.com',
        phoneNumber: '+919876543210',
        role: UserRole.senior,
      ),
    );
  });

  testWidgets('Add New Medicine modal validates inline and saves to backend cleanly', (tester) async {
    final storedMedicines = <Map<String, dynamic>>[];
    int postCalls = 0;

    final mockClient = MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/healthcare/seniors/me/medicines') && request.method == 'GET') {
        return http.Response(
          jsonEncode({'status': 'success', 'senior_id': 's-1', 'medicines': storedMedicines}),
          200,
        );
      }
      if (path.endsWith('/healthcare/seniors/me/medicines/history') && request.method == 'GET') {
        return http.Response(jsonEncode({'status': 'success', 'history': []}), 200);
      }
      if (path.endsWith('/healthcare/seniors/me/medicines') && request.method == 'POST') {
        postCalls++;
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final created = {
          'id': 'med-1',
          'name': body['name'],
          'dosage_strength': body['dosage_strength'],
          'form': body['form'],
          'meal_relation': body['meal_relation'],
          'color_code': body['color_code'],
          'remaining_quantity': body['remaining_quantity'],
          'total_quantity': body['total_quantity'],
          'instructions': body['instructions'],
          'is_active': true,
          'is_taken_today': false,
          'is_skipped_today': false,
          'needs_refill': false,
          'schedules': [
            {'id': 'sched-1', 'time': '08:00:00', 'dose': 1.0, 'is_taken': false, 'is_skipped': false}
          ],
        };
        storedMedicines.add(created);
        return http.Response(jsonEncode({'status': 'success', 'data': created}), 201);
      }
      return http.Response(jsonEncode({'detail': 'Not found'}), 404);
    });

    AuthApiService().setHttpClient(mockClient);

    await tester.pumpWidget(const MaterialApp(home: MedicinesScreen()));
    await tester.pumpAndSettle();

    // Open Add New Medicine modal via AppBar '+' button
    await tester.tap(find.byTooltip('Add Medicine'));
    await tester.pumpAndSettle();

    expect(find.text('Add New Medicine'), findsOneWidget);

    // Tapping Save Medicine without entering Medicine Name shows inline error inside modal
    final saveButton = find.widgetWithText(ElevatedButton, 'Save Medicine');
    await tester.ensureVisible(saveButton);
    await tester.tap(saveButton);
    await tester.pumpAndSettle();

    expect(find.text('Please enter the medicine name (at least 2 characters).'), findsOneWidget);
    expect(postCalls, 0);
    expect(find.text('Add New Medicine'), findsOneWidget);

    // Fill Medicine Name and tap Save Medicine
    final nameField = find.widgetWithText(TextField, 'Medicine Name *');
    await tester.enterText(nameField, 'Dolo 650');
    await tester.pumpAndSettle();

    await tester.ensureVisible(saveButton);
    await tester.tap(saveButton);
    await tester.pumpAndSettle();

    expect(postCalls, 1);
    expect(storedMedicines.length, 1);
    expect(storedMedicines.first['name'], 'Dolo 650');
    expect(find.text('Add New Medicine'), findsNothing);
    expect(find.textContaining('Dolo 650'), findsWidgets);
  });
}
