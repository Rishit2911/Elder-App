import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:elderly_seva/data/models/subscription_model.dart';
import 'package:elderly_seva/data/services/payment_service.dart';
import 'package:elderly_seva/data/services/subscription_service.dart';
import 'package:elderly_seva/features/senior/subscriptions/payment_checkout_screen.dart';
import 'package:elderly_seva/features/senior/subscriptions/payment_failure_screen.dart';
import 'package:elderly_seva/features/senior/subscriptions/payment_success_screen.dart';

class MockCheckoutPaymentService implements PaymentService {
  bool shouldSucceed = false;
  String returnedOrderId = 'order_rzp_1';
  String returnedPaymentId = 'pay_rzp_1';
  String returnedSignature = 'sig_valid_1';

  @override
  void initialize() {}

  @override
  Future<void> openCheckout({
    required String keyId,
    required String orderId,
    required double amountInr,
    required String planName,
    required String userEmail,
    required String userContact,
    required OnPaymentSuccessCallback onSuccess,
    required OnPaymentFailureCallback onFailure,
    required OnPaymentCancelledCallback onCancelled,
  }) async {
    if (shouldSucceed) {
      onSuccess(returnedOrderId, returnedPaymentId, returnedSignature);
    } else {
      onFailure(-2, 'Payment cancelled or failed');
    }
  }

  @override
  void dispose() {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late SubscriptionService subService;

  setUp(() {
    subService = SubscriptionService();
    subService.testHttpClient = null;
  });

  tearDown(() {
    subService.testHttpClient = null;
  });

  test('SubscriptionService parses plans and unsubscribed state without fake defaults', () async {
    subService.testHttpClient = MockClient((request) async {
      if (request.url.path.endsWith('/subscriptions/plans')) {
        return http.Response(
          jsonEncode({
            'plans': [
              {
                'id': 'p1',
                'plan_code': 'care_plus_monthly',
                'name': 'SeniorCare Plus',
                'description': 'Plus Care',
                'monthly_price_inr': 499.0,
                'yearly_price_inr': 4990.0,
                'features': ['SOS', 'Reminders'],
                'is_popular': true,
              }
            ],
            'source': 'database',
          }),
          200,
        );
      }
      if (request.url.path.endsWith('/subscriptions/current')) {
        return http.Response(
          jsonEncode({
            'is_active': false,
            'plan_code': null,
            'plan_name': null,
            'price_inr': 0.0,
            'status': 'none',
            'auto_renew': false,
            'features': [],
          }),
          200,
        );
      }
      return http.Response('{}', 200);
    });

    final plans = await subService.getPlans();
    expect(plans.length, equals(1));
    expect(plans.first.planCode, equals('care_plus_monthly'));
    expect(plans.first.monthlyPriceInr, equals(499.0));

    final cur = await subService.getCurrentSubscription();
    expect(cur.isActive, isFalse);
    expect(cur.status, equals('none'));
    expect(cur.planName, equals('No Active Plan'));
  });

  test('verifyPayment sends Razorpay schema keys and never activates unverified or failed payments', () async {
    Map<String, dynamic>? sentBody;

    subService.testHttpClient = MockClient((request) async {
      if (request.url.path.endsWith('/payments/verify')) {
        sentBody = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'is_verified': false,
            'status': 'pending_verification',
            'subscription_id': null,
            'message': 'RAZORPAY_KEY_SECRET not configured.',
          }),
          200,
        );
      }
      return http.Response('{}', 200);
    });

    final res = await subService.verifyPayment(
      orderId: 'order_123',
      paymentId: 'pay_456',
      signature: 'sig_789',
      planCode: 'care_plus_monthly',
      planName: 'SeniorCare Plus',
      amountInr: 588.82,
      billingInterval: 'monthly',
    );

    expect(sentBody?['razorpay_order_id'], equals('order_123'));
    expect(sentBody?['razorpay_payment_id'], equals('pay_456'));
    expect(sentBody?['razorpay_signature'], equals('sig_789'));
    expect(sentBody?['amount_inr'], equals(588.82));
    expect(sentBody?['billing_interval'], equals('monthly'));
    expect(res['is_verified'], isFalse);
    expect(subService.currentSubscription.isActive, isFalse);

    // Server error (e.g. 422 signature mismatch) must throw and NOT fabricate activation
    subService.testHttpClient = MockClient((request) async {
      return http.Response(jsonEncode({'detail': 'Payment signature verification failed.'}), 422);
    });

    await expectLater(
      () => subService.verifyPayment(
        orderId: 'order_123',
        paymentId: 'pay_456',
        signature: 'bad_sig',
        planCode: 'care_plus_monthly',
        planName: 'SeniorCare Plus',
        amountInr: 588.82,
        billingInterval: 'monthly',
      ),
      throwsException,
    );
    expect(subService.currentSubscription.isActive, isFalse);
  });

  testWidgets('PaymentCheckoutScreen blocks unconfigured Razorpay and never fakes success', (tester) async {
    subService.testHttpClient = MockClient((request) async {
      if (request.url.path.endsWith('/payments/create-order')) {
        return http.Response(
          jsonEncode({
            'gateway_order_id': 'order_ES_test',
            'amount_paise': 588820,
            'total_amount_inr': 5888.20,
            'key_id': '',
            'razorpay_configured': false,
            'status': 'created_unconfigured',
            'note': 'Live Razorpay credentials are not configured.',
          }),
          200,
        );
      }
      return http.Response('{}', 200);
    });

    const plan = SubscriptionPlanModel(
      id: 'p1',
      planCode: 'care_plus_monthly',
      name: 'SeniorCare Plus',
      tagline: 'Care',
      description: 'Plus',
      monthlyPriceInr: 499.0,
      yearlyPriceInr: 4990.0,
      features: ['SOS'],
    );

    final mockPay = MockCheckoutPaymentService();

    await tester.pumpWidget(
      MaterialApp(
        home: PaymentCheckoutScreen(
          selectedPlan: plan,
          isYearly: true,
          subscriptionService: subService,
          paymentService: mockPay,
        ),
      ),
    );

    final payBtn = find.textContaining('Pay');
    expect(payBtn, findsWidgets);
    await tester.ensureVisible(payBtn.last);
    await tester.tap(payBtn.last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(PaymentFailureScreen), findsOneWidget);
    expect(find.byType(PaymentSuccessScreen), findsNothing);
  });

  testWidgets('PaymentCheckoutScreen opens PaymentSuccessScreen only when server verifies payment', (tester) async {
    subService.testHttpClient = MockClient((request) async {
      if (request.url.path.endsWith('/payments/create-order')) {
        return http.Response(
          jsonEncode({
            'gateway_order_id': 'order_rzp_live',
            'amount_paise': 58882,
            'total_amount_inr': 588.82,
            'key_id': 'rzp_test_unit_verified',
            'razorpay_configured': true,
            'status': 'created',
          }),
          200,
        );
      }
      if (request.url.path.endsWith('/payments/verify')) {
        return http.Response(
          jsonEncode({
            'is_verified': true,
            'status': 'captured',
            'subscription_id': 'sub-999',
            'message': 'Payment verified and subscription activated.',
          }),
          200,
        );
      }
      if (request.url.path.endsWith('/subscriptions/current')) {
        return http.Response(
          jsonEncode({
            'id': 'sub-999',
            'user_id': 'u1',
            'plan_code': 'care_plus_monthly',
            'plan_name': 'SeniorCare Plus',
            'price_inr': 499.0,
            'is_active': true,
            'status': 'active',
            'start_date': '2026-12-01',
            'end_date': '2026-12-31',
            'auto_renew': true,
            'features': ['SOS'],
          }),
          200,
        );
      }
      return http.Response('{}', 200);
    });

    const plan = SubscriptionPlanModel(
      id: 'p1',
      planCode: 'care_plus_monthly',
      name: 'SeniorCare Plus',
      tagline: 'Care',
      description: 'Plus',
      monthlyPriceInr: 499.0,
      yearlyPriceInr: 4990.0,
      features: ['SOS'],
    );

    final mockPay = MockCheckoutPaymentService()
      ..shouldSucceed = true
      ..returnedOrderId = 'order_rzp_live'
      ..returnedPaymentId = 'pay_rzp_live'
      ..returnedSignature = 'valid_sig';

    await tester.pumpWidget(
      MaterialApp(
        home: PaymentCheckoutScreen(
          selectedPlan: plan,
          isYearly: false,
          subscriptionService: subService,
          paymentService: mockPay,
        ),
      ),
    );

    final payBtn = find.textContaining('Pay');
    await tester.ensureVisible(payBtn.last);
    await tester.tap(payBtn.last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(PaymentSuccessScreen), findsOneWidget);
    expect(find.byType(PaymentFailureScreen), findsNothing);
    expect(subService.currentSubscription.isActive, isTrue);
  });
}
