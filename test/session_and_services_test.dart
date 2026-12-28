import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:elderly_seva/data/models/subscription_model.dart';
import 'package:elderly_seva/data/models/user_model.dart';
import 'package:elderly_seva/data/services/api_service.dart';
import 'package:elderly_seva/data/services/auth_api_service.dart';
import 'package:elderly_seva/data/services/subscription_service.dart';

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

  group('AuthApiService Session Restoration & Single-Flight Refresh', () {
    final sampleUserJson = {
      'id': 'usr-senior-1',
      'fullName': 'Ramesh Verma',
      'phoneNumber': '+919999000011',
      'role': 'senior',
      'isActive': true,
    };

    test('returns noSession when storage is empty', () async {
      final status = await auth.restoreAndVerifySession();
      expect(status, SessionRestoreStatus.noSession);
      expect(auth.isAuthenticated, isFalse);
    });

    test('validates active token via /auth/me and returns valid', () async {
      SharedPreferences.setMockInitialValues({
        'elderly_access_token': 'valid-access',
        'elderly_refresh_token': 'valid-refresh',
        'elderly_user_profile': jsonEncode(sampleUserJson),
      });

      auth.setHttpClient(MockClient((req) async {
        expect(req.url.path, endsWith('/auth/me'));
        expect(req.headers['Authorization'], 'Bearer valid-access');
        return http.Response(jsonEncode({'success': true, 'data': sampleUserJson}), 200);
      }));

      final status = await auth.restoreAndVerifySession();
      expect(status, SessionRestoreStatus.valid);
      expect(auth.currentUser?.fullName, 'Ramesh Verma');
    });

    test('rotates tokens cleanly when /auth/me returns 401 and refresh succeeds', () async {
      SharedPreferences.setMockInitialValues({
        'elderly_access_token': 'expired-access',
        'elderly_refresh_token': 'good-refresh',
        'elderly_user_profile': jsonEncode(sampleUserJson),
      });

      auth.setHttpClient(MockClient((req) async {
        if (req.url.path.endsWith('/auth/me')) {
          return http.Response(jsonEncode({'detail': 'Token expired'}), 401);
        }
        if (req.url.path.endsWith('/auth/refresh')) {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          expect(body['refreshToken'], 'good-refresh');
          return http.Response(
            jsonEncode({
              'success': true,
              'data': {
                'access_token': 'fresh-access-2',
                'refresh_token': 'fresh-refresh-2',
                'user': sampleUserJson,
              },
            }),
            200,
          );
        }
        return http.Response('Not found', 404);
      }));

      final status = await auth.restoreAndVerifySession();
      expect(status, SessionRestoreStatus.refreshed);
      expect(auth.accessToken, 'fresh-access-2');
      expect(auth.refreshToken, 'fresh-refresh-2');
    });

    test('clears session and returns expiredOrInvalid when refresh token is revoked/reused (401)', () async {
      SharedPreferences.setMockInitialValues({
        'elderly_access_token': 'expired-access',
        'elderly_refresh_token': 'reused-refresh',
        'elderly_user_profile': jsonEncode(sampleUserJson),
      });

      auth.setHttpClient(MockClient((req) async {
        if (req.url.path.endsWith('/auth/me')) {
          return http.Response(jsonEncode({'detail': 'Expired'}), 401);
        }
        if (req.url.path.endsWith('/auth/refresh')) {
          return http.Response(jsonEncode({'detail': 'Refresh token reused/revoked'}), 401);
        }
        return http.Response('Err', 500);
      }));

      final status = await auth.restoreAndVerifySession();
      expect(status, SessionRestoreStatus.expiredOrInvalid);
      expect(auth.accessToken, isNull);
      expect(auth.refreshToken, isNull);
      expect(auth.currentUser, isNull);
    });

    test('preserves local tokens without falsely authenticating on network error', () async {
      SharedPreferences.setMockInitialValues({
        'elderly_access_token': 'stored-access',
        'elderly_refresh_token': 'stored-refresh',
        'elderly_user_profile': jsonEncode(sampleUserJson),
      });

      auth.setHttpClient(MockClient((req) async {
        throw Exception('SocketException: Network unreachable');
      }));

      final status = await auth.restoreAndVerifySession();
      expect(status, SessionRestoreStatus.networkError);
      expect(auth.accessToken, 'stored-access');
      expect(auth.refreshToken, 'stored-refresh');
    });

    test('concurrent 401 requests trigger only ONE single-flight /auth/refresh call', () async {
      await auth.setSession(
        accessToken: 'stale-access',
        refreshToken: 'single-refresh',
        user: UserModel.fromJson(sampleUserJson),
      );

      int refreshCount = 0;
      auth.setHttpClient(MockClient((req) async {
        if (req.url.path.endsWith('/auth/refresh')) {
          refreshCount++;
          await Future.delayed(const Duration(milliseconds: 25));
          return http.Response(
            jsonEncode({
              'data': {
                'access_token': 'rotated-access',
                'refresh_token': 'rotated-refresh',
              },
            }),
            200,
          );
        }
        if (req.headers['Authorization'] == 'Bearer stale-access') {
          return http.Response(jsonEncode({'detail': 'Expired'}), 401);
        }
        if (req.headers['Authorization'] == 'Bearer rotated-access') {
          return http.Response(jsonEncode({'ok': true}), 200);
        }
        return http.Response('Unauthorized', 401);
      }));

      final api = ApiService();
      // Issue two concurrent calls hitting stale-access -> 401
      final results = await Future.wait<Map<String, dynamic>>([
        api.getAdminOverview(),
        api.getMyBookings(),
      ]);

      expect(refreshCount, 1);
      expect(results[0]['ok'], isTrue);
      expect(results[1]['ok'], isTrue);
      expect(auth.accessToken, 'rotated-access');
    });

    test('logout clears session so next restart returns noSession', () async {
      await auth.setSession(
        accessToken: 'acc-1',
        refreshToken: 'ref-1',
        user: UserModel.fromJson(sampleUserJson),
      );

      auth.setHttpClient(MockClient((req) async {
        return http.Response(jsonEncode({'success': true}), 200);
      }));

      await auth.logout();
      expect(auth.accessToken, isNull);
      expect(await auth.restoreAndVerifySession(), SessionRestoreStatus.noSession);
    });
  });

  group('Subscription Catalog, Model & Honest Service Contracts', () {
    test('defaultPlans match ₹999 / ₹1999 / ₹3499 and exclude Teleconsultation', () {
      final plans = SubscriptionPlanModel.defaultPlans;
      expect(plans.length, 3);
      final byCode = {for (final p in plans) p.planCode: p};
      expect(byCode['basic_monthly']?.monthlyPriceInr, 999.0);
      expect(byCode['family_monthly']?.monthlyPriceInr, 1999.0);
      expect(byCode['premium_monthly']?.monthlyPriceInr, 3499.0);
      for (final plan in plans) {
        for (final feat in plan.features) {
          expect(feat.toLowerCase(), isNot(contains('teleconsult')));
        }
      }
    });

    test('UserSubscriptionModel.fromMap handles backend none response cleanly', () {
      final sub = UserSubscriptionModel.fromMap({
        'is_active': false,
        'plan_code': null,
        'plan_name': null,
        'status': 'none',
        'auto_renew': false,
      });
      expect(sub.status, 'none');
      expect(sub.isActive, isFalse);
      expect(sub.planCode, 'none');
      expect(sub.features, isEmpty);
    });

    test('cancelSubscription propagates server error and preserves status', () async {
      await auth.setSession(
        accessToken: 'acc-sub',
        refreshToken: 'ref-sub',
        user: UserModel.fromJson({'id': 'u1', 'fullName': 'Senior', 'phoneNumber': '+911111111111', 'role': 'senior'}),
      );

      final service = SubscriptionService();
      auth.setHttpClient(MockClient((req) async {
        if (req.url.path.endsWith('/subscriptions/current')) {
          return http.Response(
            jsonEncode({
              'id': 'sub-1',
              'user_id': 'u1',
              'plan_code': 'family_monthly',
              'plan_name': 'Family Care',
              'price_inr': 1999.0,
              'status': 'active',
              'is_active': true,
              'auto_renew': true,
              'features': ['SOS Alerts'],
            }),
            200,
          );
        }
        if (req.url.path.endsWith('/subscriptions/cancel')) {
          return http.Response(jsonEncode({'detail': 'Already cancelled or invalid'}), 409);
        }
        return http.Response('Err', 500);
      }));

      final current = await service.getCurrentSubscription();
      expect(current.status, 'active');

      await expectLater(
        () => service.cancelSubscription(subscriptionId: 'sub-1'),
        throwsA(isA<Exception>()),
      );
      expect(service.currentSubscription.status, 'active');
    });

    test('getCurrentSubscription throws on 500 instead of returning fake sampleActiveSubscription', () async {
      await auth.setSession(
        accessToken: 'acc-sub',
        refreshToken: 'ref-sub',
        user: UserModel.fromJson({'id': 'u1', 'fullName': 'Senior', 'phoneNumber': '+911111111111', 'role': 'senior'}),
      );
      auth.setHttpClient(MockClient((_) async => http.Response('Server Down', 500)));

      await expectLater(
        () => SubscriptionService().getCurrentSubscription(),
        throwsA(isA<Exception>()),
      );
    });

    test('ApiService.resolveSOS sends notes key expected by FastAPI', () async {
      await auth.setSession(
        accessToken: 'acc-sos',
        refreshToken: 'ref-sos',
        user: UserModel.fromJson({'id': 'u1', 'fullName': 'Senior', 'phoneNumber': '+911111111111', 'role': 'senior'}),
      );

      Map<String, dynamic>? capturedBody;
      auth.setHttpClient(MockClient((req) async {
        expect(req.url.path, endsWith('/emergency/sos/ev-123/resolve'));
        capturedBody = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(jsonEncode({'success': true, 'status': 'resolved'}), 200);
      }));

      await ApiService().resolveSOS(
        eventId: 'ev-123',
        resolutionStatus: 'resolved',
        resolutionNotes: 'False trigger resolved by daughter',
      );
      expect(capturedBody?['notes'], 'False trigger resolved by daughter');
      expect(capturedBody?.containsKey('resolution_notes'), isFalse);
    });

    test('AuthApiService.normalizeApiBaseUrl appends /api/v1 when omitted', () {
      expect(
        AuthApiService.normalizeApiBaseUrl('https://elder-seva-api.onrender.com'),
        'https://elder-seva-api.onrender.com/api/v1',
      );
      expect(
        AuthApiService.normalizeApiBaseUrl('https://elder-seva-api.onrender.com/'),
        'https://elder-seva-api.onrender.com/api/v1',
      );
      expect(
        AuthApiService.normalizeApiBaseUrl('https://elder-seva-api.onrender.com/api/v1/'),
        'https://elder-seva-api.onrender.com/api/v1',
      );
    });
  });
}
