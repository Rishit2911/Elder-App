import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:elderly_seva/core/utils/external_action_helper.dart';
import 'package:elderly_seva/data/models/sos_contact_model.dart';
import 'package:elderly_seva/data/services/health_api_service.dart';
import 'package:elderly_seva/data/services/step_tracking_service.dart';
import 'package:elderly_seva/features/emergency/emergency_sos_screen.dart';
import 'package:elderly_seva/features/emergency/services/fall_detection_service.dart';
import 'package:elderly_seva/features/emergency/widgets/fall_detection_overlay.dart';
import 'package:elderly_seva/features/senior/walking_history_screen.dart';

class _FakeSosHealthApiService implements HealthApiService {
  @override
  Future<List<SOSContactModel>> fetchEmergencyContacts({String seniorId = 'me'}) async {
    return const [
      SOSContactModel(
        id: 'c-1',
        name: 'Priya Sharma',
        role: 'Daughter',
        phoneNumber: '+919876543210',
        type: EmergencyType.family,
        isPrimary: true,
        icon: Icons.favorite_rounded,
      ),
    ];
  }

  @override
  Future<List<Map<String, dynamic>>> fetchSOSHistory({String seniorId = 'me'}) async {
    return [];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FallDetectionService.isAnyFallOverlayActive = false;
    ExternalActionHelper.resetTestOverrides();
  });

  test('FallDetectionService ignores normal resting gravity and detects physical fall impact', () {
    final events = <FallEvent>[];
    final service = FallDetectionService(onFallDetected: events.add);
    service.startFallDetection();

    final base = DateTime(2026, 12, 30, 12, 0, 0);
    // Normal resting samples (~9.81 m/s^2)
    for (int i = 0; i < 5; i++) {
      service.processAccelerometerSample(
        0.1,
        0.2,
        9.8,
        timestamp: base.add(Duration(milliseconds: i * 100)),
        immediateConfirm: true,
      );
    }
    expect(events, isEmpty);

    // Free fall + rotation + hard ground impact
    service.processAccelerometerSample(
      0.5,
      1.0,
      2.0,
      timestamp: base.add(const Duration(milliseconds: 600)),
      immediateConfirm: true,
    );
    service.processGyroscopeSample(3.2, 1.5, 0.8);
    service.processAccelerometerSample(
      14.0,
      16.0,
      8.0,
      timestamp: base.add(const Duration(milliseconds: 800)),
      immediateConfirm: true,
    );

    expect(events.length, 1);
    expect(events.first.status, FallStatus.potential);
    expect(service.isInFallState, isTrue);

    service.resolveFall();
    expect(service.isInFallState, isFalse);
    service.dispose();
  });

  test('StepTrackingService counts accelerometer walking waves and persists weekly summary', () async {
    final stepService = StepTrackingService();
    stepService.resetForTesting();
    await stepService.init();

    final base = DateTime(2026, 12, 30, 8, 0, 0);
    // Simulate 3 clear walking step cycles (valley then peak >= 400ms apart)
    for (int s = 0; s < 3; s++) {
      final cycleStart = base.add(Duration(milliseconds: s * 500));
      stepService.processAccelerometerSample(0.0, 0.0, 8.6, timestamp: cycleStart);
      stepService.processAccelerometerSample(
        2.0,
        2.0,
        12.5,
        timestamp: cycleStart.add(const Duration(milliseconds: 120)),
      );
    }

    expect(stepService.getCurrentSteps(), 3);

    await stepService.setDailyGoal(5000);
    await stepService.addManualSteps(47);
    expect(stepService.getCurrentSteps(), 50);

    final summary = await stepService.getWeeklySummary();
    expect(summary.dailySteps.length, 7);
    expect(summary.totalSteps, 50);
    expect(summary.bestDaySteps, 50);
  });

  testWidgets('WalkingHistoryScreen displays live steps and 7-day summary', (tester) async {
    final stepService = StepTrackingService();
    stepService.resetForTesting();
    await stepService.addManualSteps(1250);

    await tester.pumpWidget(
      const MaterialApp(
        home: WalkingHistoryScreen(initialSteps: 1250, initialGoal: 8000),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Walking & Steps'), findsOneWidget);
    expect(find.text('1250 / 8000'), findsOneWidget);
    expect(find.text('7-Day Summary'), findsOneWidget);
  });

  testWidgets('EmergencySosScreen triggers FallDetectionOverlay on test alert and builds GPS SMS URI', (tester) async {
    final launchedUris = <Uri>[];
    ExternalActionHelper.setTestOverrides(
      canLaunch: (_) async => true,
      launcher: (uri) async {
        launchedUris.add(uri);
        return true;
      },
    );

    await tester.pumpWidget(
      MaterialApp(
        home: EmergencySosScreen(
          apiService: _FakeSosHealthApiService(),
          locationProvider: () async => Position(
            longitude: 77.5946,
            latitude: 12.9716,
            timestamp: DateTime(2026, 12, 30),
            accuracy: 5.0,
            altitude: 0.0,
            altitudeAccuracy: 0.0,
            heading: 0.0,
            headingAccuracy: 0.0,
            speed: 0.0,
            speedAccuracy: 0.0,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Send GPS via SMS button next to emergency contact
    final smsBtn = find.byTooltip('Send SOS GPS via SMS');
    await tester.ensureVisible(smsBtn);
    await tester.pumpAndSettle();
    await tester.tap(smsBtn);
    await tester.pump();
    expect(launchedUris.length, 1);
    expect(launchedUris.first.scheme, 'sms');
    expect(launchedUris.first.queryParameters['body'], contains('12.971600,77.594600'));

    // Test Fall Alert button shows FallDetectionOverlay cleanly
    final testAlertBtn = find.text('Test Alert');
    await tester.ensureVisible(testAlertBtn);
    await tester.pumpAndSettle();
    await tester.tap(testAlertBtn);
    await tester.pump();
    expect(find.byType(FallDetectionOverlay), findsOneWidget);
  });
}
