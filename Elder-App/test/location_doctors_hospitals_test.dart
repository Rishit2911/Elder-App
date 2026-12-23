import 'dart:convert';

import 'package:elderly_seva/core/utils/external_action_helper.dart';
import 'package:elderly_seva/data/services/api_service.dart';
import 'package:elderly_seva/features/senior/doctor/doctor_consultation_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  tearDown(() {
    ExternalActionHelper.resetTestOverrides();
  });

  testWidgets('DoctorConsultationScreen sends GPS coords and launches Directions for nearby clinic', (tester) async {
    final launchedUris = <Uri>[];
    ExternalActionHelper.setTestOverrides(
      canLaunch: (_) async => true,
      launcher: (uri) async {
        launchedUris.add(uri);
        return true;
      },
    );

    final api = ApiService();
    addTearDown(() => api.testHttpClient = null);
    String? sentLat;
    String? sentLng;

    api.testHttpClient = MockClient((req) async {
      if (req.url.path == '/api/v1/consultations/family-doctor') {
        return http.Response(jsonEncode({'has_family_doctor': false}), 200);
      }
      if (req.url.path == '/api/v1/consultations/appointments') {
        return http.Response(jsonEncode({'appointments': []}), 200);
      }
      if (req.url.path == '/api/v1/consultations/doctors') {
        sentLat = req.url.queryParameters['latitude'];
        sentLng = req.url.queryParameters['longitude'];
        return http.Response(
          jsonEncode({
            'success': true,
            'resolved_location': 'Bandra West, Mumbai',
            'query_coordinates': {'latitude': 19.0596, 'longitude': 72.8295, 'radius_km': 10.0},
            'doctors': [
              {
                'id': 'nom-doc-1',
                'full_name': 'Bandra Care Clinic',
                'specialization': 'General Medicine',
                'clinic_address': 'Hill Road, Bandra West, Mumbai',
                'contact_phone': '+912226401111',
                'available_days': 'Mon-Sat',
                'available_hours': '09:00-19:00',
                'latitude': 19.0550,
                'longitude': 72.8300,
                'distance_km': 0.6,
                'is_platform_verified': false,
                'can_book_in_app': false,
                'source': 'OpenStreetMap Nominatim',
              }
            ],
          }),
          200,
        );
      }
      return http.Response(jsonEncode({}), 404);
    });

    await tester.pumpWidget(
      MaterialApp(
        home: DoctorConsultationScreen(
          apiService: api,
          locationProvider: () async => Position(
            longitude: 72.8295,
            latitude: 19.0596,
            timestamp: DateTime.now(),
            accuracy: 10,
            altitude: 0,
            altitudeAccuracy: 0,
            heading: 0,
            headingAccuracy: 0,
            speed: 0,
            speedAccuracy: 0,
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(sentLat, '19.0596');
    expect(sentLng, '72.8295');
    expect(find.text('Bandra Care Clinic'), findsOneWidget);
    expect(find.text('0.6 km away'), findsOneWidget);
    expect(find.text('Nearby Clinic'), findsOneWidget);

    await tester.tap(find.text('Directions'));
    await tester.pumpAndSettle();
    expect(launchedUris.any((u) => u.host == 'www.google.com'), isTrue);
  });

  testWidgets('DoctorConsultationScreen handles denied GPS and supports manual location search', (tester) async {
    final api = ApiService();
    addTearDown(() => api.testHttpClient = null);
    String? searchedQuery;

    api.testHttpClient = MockClient((req) async {
      if (req.url.path == '/api/v1/consultations/family-doctor') {
        return http.Response(jsonEncode({'has_family_doctor': false}), 200);
      }
      if (req.url.path == '/api/v1/consultations/appointments') {
        return http.Response(jsonEncode({'appointments': []}), 200);
      }
      if (req.url.path == '/api/v1/consultations/doctors') {
        searchedQuery = req.url.queryParameters['location_query'];
        return http.Response(
          jsonEncode({
            'success': true,
            'resolved_location': 'Indiranagar, Bengaluru',
            'doctors': searchedQuery == 'Indiranagar Bengaluru'
                ? [
                    {
                      'id': 'nom-doc-2',
                      'full_name': 'Indiranagar Polyclinic',
                      'specialization': 'Clinic',
                      'clinic_address': '100 Feet Road, Indiranagar, Bengaluru',
                      'distance_km': 1.2,
                      'is_platform_verified': false,
                      'can_book_in_app': false,
                    }
                  ]
                : [],
          }),
          200,
        );
      }
      return http.Response(jsonEncode({}), 404);
    });

    await tester.pumpWidget(
      MaterialApp(
        home: DoctorConsultationScreen(
          apiService: api,
          locationServiceEnabledCheck: () async => true,
          permissionCheck: () async => LocationPermission.denied,
          permissionRequest: () async => LocationPermission.denied,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Location permission denied'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Indiranagar Bengaluru');
    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();

    expect(searchedQuery, 'Indiranagar Bengaluru');
    expect(find.text('Indiranagar Polyclinic'), findsOneWidget);
  });

  testWidgets('Clinic Contact & Hours dialog shows top-right cross & Directions without Schedule Visit', (tester) async {
    final launchedUris = <Uri>[];
    ExternalActionHelper.setTestOverrides(
      canLaunch: (_) async => true,
      launcher: (uri) async {
        launchedUris.add(uri);
        return true;
      },
    );

    final api = ApiService();
    addTearDown(() => api.testHttpClient = null);
    api.testHttpClient = MockClient((req) async {
      if (req.url.path == '/api/v1/consultations/family-doctor') {
        return http.Response(jsonEncode({'has_family_doctor': false}), 200);
      }
      if (req.url.path == '/api/v1/consultations/appointments') {
        return http.Response(jsonEncode({'appointments': []}), 200);
      }
      if (req.url.path == '/api/v1/consultations/doctors') {
        return http.Response(
          jsonEncode({
            'success': true,
            'resolved_location': 'Bandra West, Mumbai',
            'doctors': [
              {
                'id': 'doc-verified-1',
                'full_name': 'Dr. Priya Nair',
                'specialization': 'Geriatric Medicine',
                'clinic_address': 'Pali Hill, Bandra West, Mumbai',
                'contact_phone': '+919822001122',
                'available_days': 'Mon-Fri',
                'available_hours': '10:00 - 14:00',
                'consultation_fee': 600,
                'rating_average': 4.9,
                'is_platform_verified': true,
                'can_book_in_app': true,
              }
            ],
          }),
          200,
        );
      }
      return http.Response(jsonEncode({}), 404);
    });

    await tester.pumpWidget(
      MaterialApp(
        home: DoctorConsultationScreen(
          apiService: api,
          locationProvider: () async => Position(
            longitude: 72.8295,
            latitude: 19.0596,
            timestamp: DateTime.now(),
            accuracy: 10,
            altitude: 0,
            altitudeAccuracy: 0,
            heading: 0,
            headingAccuracy: 0,
            speed: 0,
            speedAccuracy: 0,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Visit'));
    await tester.pumpAndSettle();

    expect(find.text('Clinic Contact & Hours'), findsOneWidget);
    expect(find.text('Schedule Visit'), findsNothing);
    expect(find.text('Close'), findsNothing);
    expect(find.byIcon(Icons.close_rounded), findsOneWidget);
    expect(find.text('Call Clinic'), findsOneWidget);

    // Tap Directions inside the dialog
    await tester.tap(find.text('Directions').last);
    await tester.pumpAndSettle();
    expect(launchedUris.any((u) => u.host == 'www.google.com'), isTrue);

    // Open again and close via top-right X
    await tester.tap(find.text('Visit'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();
    expect(find.text('Clinic Contact & Hours'), findsNothing);
  });
}
