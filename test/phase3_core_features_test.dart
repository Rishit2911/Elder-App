import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';

import 'package:elderly_seva/data/models/sos_contact_model.dart';
import 'package:elderly_seva/data/services/health_api_service.dart';
import 'package:elderly_seva/features/emergency/emergency_sos_screen.dart';

class FakeHealthApiService implements HealthApiService {
  double? lastSosLat;
  double? lastSosLng;
  int sosCallCount = 0;

  @override
  Future<List<SOSContactModel>> fetchEmergencyContacts({String seniorId = 'me'}) async => [];

  @override
  Future<List<Map<String, dynamic>>> fetchSOSHistory({String seniorId = 'me'}) async => [];

  @override
  Future<Map<String, dynamic>> triggerSOS({
    required double latitude,
    required double longitude,
    String? approximateAddress,
    String triggerSource = 'in_app_button',
  }) async {
    sosCallCount++;
    lastSosLat = latitude;
    lastSosLng = longitude;
    return {
      'sos_event_id': 'sos-evt-1',
      'notified_contacts_count': 1,
      'message': 'Dispatched',
    };
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Position _makePosition(double lat, double lng) {
  return Position(
    latitude: lat,
    longitude: lng,
    timestamp: DateTime(2026, 12, 1, 12, 0),
    accuracy: 10.0,
    altitude: 0.0,
    altitudeAccuracy: 0.0,
    heading: 0.0,
    headingAccuracy: 0.0,
    speed: 0.0,
    speedAccuracy: 0.0,
  );
}

void main() {
  testWidgets('EmergencySosScreen uses real device GPS coordinates and never hardcodes fake coordinates', (tester) async {
    final fakeApi = FakeHealthApiService();

    await tester.pumpWidget(
      MaterialApp(
        home: EmergencySosScreen(
          apiService: fakeApi,
          locationProvider: () async => _makePosition(19.0760, 72.8777),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.textContaining('19.0760, 72.8777'), findsOneWidget);
    expect(find.textContaining('28.5355'), findsNothing);
    expect(find.textContaining('42 Lotus Villa'), findsNothing);

    final sosFinder = find.text('SOS');
    await tester.ensureVisible(sosFinder);
    await tester.tap(sosFinder);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(fakeApi.sosCallCount, equals(1));
    expect(fakeApi.lastSosLat, equals(19.0760));
    expect(fakeApi.lastSosLng, equals(72.8777));
  });

  testWidgets('EmergencySosScreen handles GPS failure safely without fabricating coordinates', (tester) async {
    final fakeApi = FakeHealthApiService();

    await tester.pumpWidget(
      MaterialApp(
        home: EmergencySosScreen(
          apiService: fakeApi,
          locationProvider: () async => throw Exception('Location permission denied'),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('GPS Location Unavailable'), findsOneWidget);
    expect(find.textContaining('28.5355'), findsNothing);

    final sosFinder = find.text('SOS');
    await tester.ensureVisible(sosFinder);
    await tester.tap(sosFinder);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(fakeApi.sosCallCount, equals(0));
  });
}
