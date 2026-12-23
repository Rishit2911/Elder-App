import 'dart:convert';
import 'dart:io';

import 'package:elderly_seva/core/utils/external_action_helper.dart';
import 'package:elderly_seva/core/utils/file_viewer_stub.dart';
import 'package:elderly_seva/data/services/api_service.dart';
import 'package:elderly_seva/features/caregiver/visit_detail_screen.dart';
import 'package:elderly_seva/data/models/caregiver_model.dart';
import 'package:elderly_seva/features/doctor/doctor_dashboard_screen.dart';
import 'package:elderly_seva/features/senior/hospitals/nearby_hospitals_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:open_filex/open_filex.dart';

void main() {
  tearDown(() {
    ExternalActionHelper.resetTestOverrides();
    MobileDocumentViewer.resetTestOverrides();
  });

  test('Area 1: ExternalActionHelper normalizes phone numbers and builds tel/sms/maps URIs', () {
    expect(ExternalActionHelper.normalizePhoneNumber('+91 98112 23344'), '+919811223344');
    expect(ExternalActionHelper.normalizePhoneNumber('112'), '112');
    expect(ExternalActionHelper.normalizePhoneNumber('--'), isNull);
    expect(ExternalActionHelper.normalizePhoneNumber('N/A'), isNull);

    final telUri = ExternalActionHelper.buildPhoneUri('+91 98112 23344');
    expect(telUri?.scheme, 'tel');
    expect(telUri?.path, '+919811223344');

    final smsUri = ExternalActionHelper.buildSmsUri('9811223344', body: 'Hello family');
    expect(smsUri?.scheme, 'sms');
    expect(smsUri?.queryParameters['body'], 'Hello family');

    final mapsUri = ExternalActionHelper.buildMapsUri(latitude: 28.6139, longitude: 77.2090);
    expect(mapsUri?.host, 'www.google.com');
    expect(mapsUri?.queryParameters['query'], '28.613900,77.209000');
  });

  testWidgets('Area 1 & Area 3: NearbyHospitalsScreen uses GPS coords, manual search, and launches tel/maps', (tester) async {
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
        expect(req.url.path, '/api/v1/consultations/nearby-hospitals');
        if (req.url.queryParameters.containsKey('latitude')) {
          expect(req.url.queryParameters['latitude'], '28.6139');
          expect(req.url.queryParameters['longitude'], '77.209');
        }
        return http.Response(
          jsonEncode({
            'provider': 'overpass',
            'hospitals': [
              {
                'id': 'osm-1',
                'name': 'AIIMS Trauma',
                'address': 'Ansari Nagar, New Delhi',
                'latitude': 28.5672,
                'longitude': 77.2100,
                'distance_km': 5.2,
                'phone': '01126588500',
                'emergency_verified': true,
                'source': 'OpenStreetMap Overpass',
              }
            ],
          }),
          200,
        );
      });

    await tester.pumpWidget(
      MaterialApp(
        home: NearbyHospitalsScreen(
          apiService: api,
          locationProvider: () async => Position(
            longitude: 77.2090,
            latitude: 28.6139,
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
    expect(find.text('AIIMS Trauma'), findsOneWidget);
    expect(find.text('Emergency Verified'), findsOneWidget);

    await tester.tap(find.text('Directions'));
    await tester.pumpAndSettle();
    expect(launchedUris.any((u) => u.host == 'www.google.com'), isTrue);

    await tester.tap(find.text('Call Hospital'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Call Now'));
    await tester.pumpAndSettle();
    expect(launchedUris.any((u) => u.scheme == 'tel' && u.path == '01126588500'), isTrue);
  });

  testWidgets('Area 3: NearbyHospitalsScreen handles denied GPS permission and manual search fallback', (tester) async {
    String? searchedLocation;
    final api = ApiService();
    addTearDown(() => api.testHttpClient = null);
    api.testHttpClient = MockClient((req) async {
        searchedLocation = req.url.queryParameters['location_query'];
        return http.Response(jsonEncode({'provider': 'overpass', 'hospitals': []}), 200);
      });

    await tester.pumpWidget(
      MaterialApp(
        home: NearbyHospitalsScreen(
          apiService: api,
          locationServiceEnabledCheck: () async => true,
          permissionCheck: () async => LocationPermission.denied,
          permissionRequest: () async => LocationPermission.denied,
        ),
      ),
    );

    await tester.pumpAndSettle();
    expect(find.textContaining('Location permission denied'), findsAtLeastNWidgets(1));

    await tester.enterText(find.byType(TextField), 'Bandra Mumbai');
    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();

    expect(searchedLocation, 'Bandra Mumbai');
  });

  test('Area 2: MobileDocumentViewer strips token param, rejects traversal/errors, saves PDF, and opens', () async {
    final tempRoot = await Directory.systemTemp.createTemp('elderly_seva_doc_test_');
    addTearDown(() async {
      if (await tempRoot.exists()) await tempRoot.delete(recursive: true);
    });

    Uri? capturedUri;
    String? openedPath;
    String? openedMime;

    MobileDocumentViewer.setTestOverrides(
      tempDirProvider: () async => tempRoot,
      authenticatedGet: (uri, headers) async {
        capturedUri = uri;
        return http.Response.bytes(
          [0x25, 0x50, 0x44, 0x46, 0x2D, 0x31, 0x2E, 0x34],
          200,
          headers: {
            'content-type': 'application/pdf',
            'content-disposition': 'inline; filename="../../evil_report.pdf"',
          },
        );
      },
      fileOpener: (path, {mimeType}) async {
        openedPath = path;
        openedMime = mimeType;
        return OpenResult(type: ResultType.done, message: 'done');
      },
    );

    final savedPath = await MobileDocumentViewer.downloadAndOpen(
      url: 'http://localhost:8000/api/v1/healthcare/seniors/me/documents/doc-1/download?token=secret-jwt',
      filename: '../../user_rx.pdf',
    );

    expect(capturedUri?.queryParameters.containsKey('token'), isFalse);
    expect(openedPath, savedPath);
    expect(openedMime, 'application/pdf');
    expect(savedPath.contains('..'), isFalse);
    expect(savedPath.endsWith('.pdf'), isTrue);
    expect(await File(savedPath).exists(), isTrue);

    // Unauthorized 403 error rejects cleanly
    MobileDocumentViewer.setTestOverrides(
      tempDirProvider: () async => tempRoot,
      authenticatedGet: (_, _) async => http.Response('{"detail":"Forbidden"}', 403),
    );
    await expectLater(
      () => MobileDocumentViewer.downloadAndOpen(url: 'http://localhost:8000/doc'),
      throwsA(isA<MobileFileDownloadException>()),
    );
  });

  testWidgets('Area 5: VisitDetailScreen validates BP format & DoctorDashboardScreen loads appointments', (tester) async {
    final visit = CareVisitModel(
      id: '11111111-1111-1111-1111-111111111111',
      seniorId: '22222222-2222-2222-2222-222222222222',
      seniorName: 'Ramesh',
      address: 'Home',
      scheduledDate: '12/12/2026',
      scheduledTime: '10:00 - 12:00',
      status: VisitStatus.inProgress,
      careInstructions: 'Check vitals',
      tasks: const [],
    );

    await tester.pumpWidget(MaterialApp(home: VisitDetailScreen(visit: visit)));
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextField, 'BP (mmHg)'), 'invalidbp');
    await tester.ensureVisible(find.text('Submit & Sign Off Care Report'));
    await tester.tap(find.text('Submit & Sign Off Care Report'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Blood pressure must match format'), findsOneWidget);

    final docApi = ApiService();
    addTearDown(() => docApi.testHttpClient = null);
    docApi.testHttpClient = MockClient((req) async {
        if (req.url.path.endsWith('/consultations/doctors/me')) {
          return http.Response(
            jsonEncode({
              'full_name': 'Dr. Sharma',
              'specialization': 'Geriatrics',
              'is_verified': true,
              'clinic_address': 'MI Road',
              'available_hours': '10:00-18:00',
            }),
            200,
          );
        }
        if (req.url.path.endsWith('/consultations/appointments')) {
          return http.Response(
            jsonEncode({
              'appointments': [
                {
                  'id': 'appt-1',
                  'senior_name': 'Sita Devi',
                  'senior_blood_group': 'O+',
                  'appointment_type': 'clinic_visit',
                  'status': 'scheduled',
                  'reason_for_consultation': 'Routine BP Checkup',
                  'scheduled_time': '2026-12-13T10:00:00Z',
                }
              ],
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      });

    await tester.pumpWidget(MaterialApp(home: DoctorDashboardScreen(apiService: docApi)));
    await tester.pumpAndSettle();
    expect(find.textContaining('Sita Devi'), findsOneWidget);
    expect(find.text('Log Vitals'), findsOneWidget);
    expect(find.text('Speak / बोलें'), findsOneWidget);
  });
}
