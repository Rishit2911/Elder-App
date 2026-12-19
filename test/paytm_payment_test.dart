import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:elderly_seva/core/utils/paytm_checkout_bridge.dart';
import 'package:elderly_seva/data/models/subscription_model.dart';
import 'package:elderly_seva/data/services/payment_service.dart';
import 'package:elderly_seva/data/services/subscription_service.dart';
import 'package:elderly_seva/features/senior/subscriptions/payment_checkout_screen.dart';
import 'package:elderly_seva/features/senior/subscriptions/payment_failure_screen.dart';
import 'package:elderly_seva/features/senior/subscriptions/payment_pending_screen.dart';
import 'package:elderly_seva/features/senior/subscriptions/payment_success_screen.dart';
import 'package:elderly_seva/features/senior/subscriptions/subscription_management_screen.dart';

void main() {
  late SubscriptionService subService;
  late PaymentService payService;

  const samplePlan = SubscriptionPlanModel(
    id: 'plan-family',
    planCode: 'family_monthly',
    name: 'Family Care',
    tagline: 'Complete family-connected geriatric care',
    description: 'Complete care',
    monthlyPriceInr: 1999.0,
    yearlyPriceInr: 19990.0,
    features: ['24x7 SOS', 'Family Dashboard'],
  );

  setUp(() {
    subService = SubscriptionService();
    subService.testHttpClient = null;
    payService = PaymentService();
    payService.testPaytmRunner = null;
  });

  tearDown(() {
    subService.testHttpClient = null;
    payService.testPaytmRunner = null;
  });

  testWidgets('Provider selection lets user choose Paytm and updates checkout CTA', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: PaymentCheckoutScreen(
          selectedPlan: samplePlan,
          isYearly: false,
          subscriptionService: subService,
          paymentService: payService,
        ),
      ),
    );

    expect(find.text('Razorpay All-in-One Gateway'), findsOneWidget);
    expect(find.text('Paytm Payment Gateway'), findsOneWidget);
    expect(find.textContaining('with Razorpay'), findsOneWidget);

    await tester.ensureVisible(find.text('Paytm Payment Gateway'));
    await tester.tap(find.text('Paytm Payment Gateway'));
    await tester.pumpAndSettle();

    expect(find.textContaining('with Paytm'), findsOneWidget);
  });

  testWidgets('Paytm unconfigured fails closed cleanly without fake activation', (tester) async {
    subService.testHttpClient = MockClient((request) async {
      expect(request.url.path, '/api/v1/payments/paytm/initiate');
      return http.Response(
        jsonEncode({
          'gateway_order_id': 'PTM_UNCONF_1',
          'mid': '',
          'txn_token': '',
          'paytm_configured': false,
          'status': 'created_unconfigured',
          'note': 'PAYTM CREDENTIALS NOT CONFIGURED',
        }),
        200,
      );
    });

    await tester.pumpWidget(
      MaterialApp(
        home: PaymentCheckoutScreen(
          selectedPlan: samplePlan,
          isYearly: false,
          initialGateway: 'paytm',
          subscriptionService: subService,
          paymentService: payService,
        ),
      ),
    );

    await tester.ensureVisible(find.textContaining('with Paytm'));
    await tester.tap(find.textContaining('with Paytm'));
    await tester.pumpAndSettle();

    expect(find.byType(PaymentFailureScreen), findsOneWidget);
    expect(find.textContaining('with Paytm'), findsOneWidget);
    expect(find.byType(PaymentSuccessScreen), findsNothing);
  });

  testWidgets('Paytm checkout cancellation keeps user on checkout and shows message', (tester) async {
    subService.testHttpClient = MockClient((request) async {
      if (request.url.path.endsWith('/payments/paytm/initiate')) {
        return http.Response(
          jsonEncode({
            'gateway_order_id': 'PTM_CANCEL_1',
            'mid': 'TESTMID123',
            'txn_token': 'tok_cancel_1',
            'amount': '2358.82',
            'callback_url': 'https://securestage.paytmpayments.com/theia/paytmCallback?ORDER_ID=PTM_CANCEL_1',
            'is_staging': true,
            'checkout_host': 'https://securestage.paytmpayments.com',
            'paytm_configured': true,
          }),
          200,
        );
      }
      fail('Verify must not be called on cancelled checkout');
    });

    payService.testPaytmRunner = ({
      required String mid,
      required String orderId,
      required String amount,
      required String txnToken,
      required String callbackUrl,
      required bool isStaging,
      required String checkoutHost,
    }) async {
      return const PaytmCheckoutPlatformResult(
        outcome: PaytmCheckoutOutcome.cancelled,
        errorCode: '141',
        errorMessage: 'User cancelled',
      );
    };

    await tester.pumpWidget(
      MaterialApp(
        home: PaymentCheckoutScreen(
          selectedPlan: samplePlan,
          isYearly: false,
          initialGateway: 'paytm',
          subscriptionService: subService,
          paymentService: payService,
        ),
      ),
    );

    await tester.ensureVisible(find.textContaining('with Paytm'));
    await tester.tap(find.textContaining('with Paytm'));
    await tester.pumpAndSettle();

    expect(find.byType(PaymentCheckoutScreen), findsOneWidget);
    expect(find.textContaining('Paytm checkout was cancelled'), findsOneWidget);
  });

  testWidgets('Paytm pending verification renders PaymentPendingScreen and activates only after verified capture', (tester) async {
    int verifyCalls = 0;
    subService.testHttpClient = MockClient((request) async {
      if (request.url.path.endsWith('/payments/paytm/initiate')) {
        return http.Response(
          jsonEncode({
            'gateway_order_id': 'PTM_PEND_1',
            'mid': 'TESTMID123',
            'txn_token': 'tok_pend_1',
            'amount': '2358.82',
            'callback_url': 'https://securestage.paytmpayments.com/theia/paytmCallback?ORDER_ID=PTM_PEND_1',
            'is_staging': true,
            'checkout_host': 'https://securestage.paytmpayments.com',
            'paytm_configured': true,
          }),
          200,
        );
      }
      if (request.url.path.endsWith('/payments/paytm/verify')) {
        verifyCalls++;
        if (verifyCalls == 1) {
          return http.Response(
            jsonEncode({
              'is_verified': false,
              'provider': 'paytm',
              'status': 'pending_verification',
              'order_id': 'PTM_PEND_1',
              'message': 'Awaiting UPI settlement',
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'is_verified': true,
            'provider': 'paytm',
            'status': 'captured',
            'order_id': 'PTM_PEND_1',
            'payment_id': 'TXN_CAPTURED_1',
            'subscription_id': 'sub-ptm-1',
            'plan_code': 'family_monthly',
            'end_date': '2027-01-12',
            'message': 'Paytm payment verified server-side and subscription activated.',
          }),
          200,
        );
      }
      if (request.url.path.endsWith('/subscriptions/entitlement')) {
        return http.Response(jsonEncode({'entitled': true, 'provider_name': 'paytm'}), 200);
      }
      if (request.url.path.endsWith('/subscriptions/current')) {
        return http.Response(
          jsonEncode({
            'id': 'sub-ptm-1',
            'user_id': 'u1',
            'plan_code': 'family_monthly',
            'plan_name': 'Family Care',
            'price_inr': 1999.0,
            'is_active': true,
            'status': 'active',
            'provider_name': 'paytm',
            'start_date': '2026-12-12',
            'end_date': '2027-01-12',
            'auto_renew': true,
            'features': ['24x7 SOS'],
          }),
          200,
        );
      }
      return http.Response('{}', 200);
    });

    payService.testPaytmRunner = ({
      required String mid,
      required String orderId,
      required String amount,
      required String txnToken,
      required String callbackUrl,
      required bool isStaging,
      required String checkoutHost,
    }) async {
      return const PaytmCheckoutPlatformResult(
        outcome: PaytmCheckoutOutcome.completed,
        callbackPayload: {'ORDERID': 'PTM_PEND_1', 'STATUS': 'PENDING'},
      );
    };

    await tester.pumpWidget(
      MaterialApp(
        home: PaymentCheckoutScreen(
          selectedPlan: samplePlan,
          isYearly: false,
          initialGateway: 'paytm',
          subscriptionService: subService,
          paymentService: payService,
        ),
      ),
    );

    await tester.ensureVisible(find.textContaining('with Paytm'));
    await tester.tap(find.textContaining('with Paytm'));
    await tester.pumpAndSettle();

    expect(find.byType(PaymentPendingScreen), findsOneWidget);
    expect(find.text('Payment Verification Pending'), findsOneWidget);

    await tester.ensureVisible(find.text('Verify Status Now'));
    await tester.tap(find.text('Verify Status Now'));
    await tester.pumpAndSettle();

    expect(find.byType(PaymentSuccessScreen), findsOneWidget);
    expect(find.text('Paytm Order ID'), findsOneWidget);
    expect(subService.currentSubscription.isActive, isTrue);
    expect(subService.currentSubscription.providerName, 'paytm');
  });

  testWidgets('SubscriptionManagementScreen shows provider labels across Razorpay & Paytm history', (tester) async {
    subService.testHttpClient = MockClient((request) async {
      if (request.url.path.endsWith('/subscriptions/current')) {
        return http.Response(
          jsonEncode({
            'id': 'sub-ptm-2',
            'user_id': 'u1',
            'plan_code': 'family_monthly',
            'plan_name': 'Family Care',
            'price_inr': 1999.0,
            'is_active': true,
            'status': 'active',
            'provider_name': 'paytm',
            'payment_mode': 'one_time',
            'start_date': '2026-12-12',
            'end_date': '2027-01-12',
            'auto_renew': false,
            'features': ['24x7 SOS'],
          }),
          200,
        );
      }
      if (request.url.path.endsWith('/payments/history')) {
        return http.Response(
          jsonEncode({
            'transactions': [
              {
                'id': 'tx-1',
                'gateway_order_id': 'PTM_HIST_1',
                'gateway_payment_id': 'TXN_PTM_1',
                'amount_inr': 2358.82,
                'purpose': 'subscription',
                'gateway_provider': 'paytm',
                'payment_method': 'UPI',
                'status': 'captured',
                'created_at': '2026-12-12T10:00:00Z',
              },
              {
                'id': 'tx-2',
                'gateway_order_id': 'order_RZP_2',
                'gateway_payment_id': 'pay_RZP_2',
                'amount_inr': 1178.82,
                'purpose': 'subscription',
                'gateway_provider': 'razorpay',
                'status': 'captured',
                'created_at': '2026-11-12T10:00:00Z',
              },
            ],
            'count': 2,
          }),
          200,
        );
      }
      return http.Response('{}', 200);
    });

    await tester.pumpWidget(const MaterialApp(home: SubscriptionManagementScreen()));
    await tester.pumpAndSettle();

    expect(find.text('Paytm'), findsWidgets);
    expect(find.text('PAYTM'), findsOneWidget);
    expect(find.text('RAZORPAY'), findsOneWidget);
  });
}
