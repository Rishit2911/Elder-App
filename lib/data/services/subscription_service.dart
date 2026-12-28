import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../models/subscription_model.dart';
import 'api_service.dart';
import 'auth_api_service.dart';

/// Subscription & Payment orchestration service interfacing with the backend.
/// Strictly implements server-side order generation and signature verification.
class SubscriptionService {
  static final SubscriptionService _instance = SubscriptionService._internal();
  factory SubscriptionService() => _instance;
  SubscriptionService._internal();

  final ApiService _api = ApiService();
  final AuthApiService _auth = AuthApiService();

  @visibleForTesting
  http.Client? testHttpClient;

  http.Client get _client => testHttpClient ?? _auth.httpClient;

  String get _baseUrl => _api.baseUrl;

  Future<http.Response> _send(
    Future<http.Response> Function(Map<String, String> headers) requestFn,
  ) {
    if (testHttpClient != null) {
      return requestFn(_headers);
    }
    return _auth.sendAuthenticatedRequest(requestFn);
  }

  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        if (_auth.accessToken != null && _auth.accessToken!.isNotEmpty)
          'Authorization': 'Bearer ${_auth.accessToken}',
      };

  // Cached state starts empty/none until fetched from backend.
  UserSubscriptionModel _activeSubscription = UserSubscriptionModel.empty();
  List<PaymentTransactionModel> _transactions = <PaymentTransactionModel>[];

  UserSubscriptionModel get currentSubscription => _activeSubscription;
  List<PaymentTransactionModel> get transactions => List.unmodifiable(_transactions);

  /// 1. Fetch available membership plans
  /// Integrates with: GET /api/v1/subscriptions/plans
  Future<List<SubscriptionPlanModel>> getPlans() async {
    try {
      final uri = Uri.parse('$_baseUrl/subscriptions/plans');
      final res = (_auth.accessToken != null && _auth.accessToken!.isNotEmpty)
          ? await _send((h) => _client.get(uri, headers: h))
              .timeout(const Duration(seconds: 25))
          : await _client.get(uri, headers: _headers).timeout(const Duration(seconds: 25));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final data = jsonDecode(res.body);
        final list = (data['plans'] ?? data['data'] ?? data) as List;
        return list.map((item) => SubscriptionPlanModel.fromMap(item as Map<String, dynamic>)).toList();
      }
    } catch (e) {
      debugPrint('[SubscriptionService] getPlans backend notice: $e (Using standard catalog plans)');
    }
    return SubscriptionPlanModel.defaultPlans;
  }

  /// 2. Fetch current active subscription for user
  /// Integrates with: GET /api/v1/subscriptions/current
  Future<UserSubscriptionModel> getCurrentSubscription() async {
    final uri = Uri.parse('$_baseUrl/subscriptions/current');
    final res = await _send((h) => _client.get(uri, headers: h))
        .timeout(const Duration(seconds: 25));
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      _activeSubscription = UserSubscriptionModel.fromMap(data);
      return _activeSubscription;
    }
    String detail = 'Failed to fetch current subscription (HTTP ${res.statusCode})';
    try {
      final decoded = jsonDecode(res.body);
      if (decoded is Map && decoded['detail'] != null) {
        detail = decoded['detail'].toString();
      }
    } catch (_) {}
    throw Exception(detail);
  }

  /// 3. Create payment order on backend
  /// Integrates with: POST /api/v1/payments/create-order
  /// Backend must create Razorpay order with currency INR and return gateway_order_id
  Future<Map<String, dynamic>> createPaymentOrder({
    required String planCode,
    required double amountInr,
    required String billingInterval,
  }) async {
    try {
      final uri = Uri.parse('$_baseUrl/payments/create-order');
      final body = jsonEncode({
        'plan_code': planCode,
        'amount_inr': amountInr,
        'currency': 'INR',
        'billing_interval': billingInterval,
        'purpose': 'subscription',
      });

      final res = await _send((h) => _client.post(uri, headers: h, body: body))
          .timeout(const Duration(seconds: 25));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      }
      String detail = 'Backend returned status ${res.statusCode}';
      try {
        final decoded = jsonDecode(res.body);
        if (decoded is Map && decoded['detail'] != null) {
          detail = decoded['detail'].toString();
        }
      } catch (_) {}
      throw Exception(detail);
    } catch (e) {
      debugPrint('[SubscriptionService] createPaymentOrder backend error: $e');
      rethrow;
    }
  }

  /// 4. Server-Side Signature Verification & Subscription Activation
  /// Integrates with: POST /api/v1/payments/verify
  /// Security requirement: Never trust client success callback alone
  Future<Map<String, dynamic>> verifyPayment({
    required String orderId,
    required String paymentId,
    required String signature,
    required String planCode,
    required String planName,
    required double amountInr,
    String billingInterval = 'yearly',
  }) async {
    final uri = Uri.parse('$_baseUrl/payments/verify');
    final body = jsonEncode({
      'razorpay_order_id': orderId,
      'razorpay_payment_id': paymentId,
      'razorpay_signature': signature,
      'plan_code': planCode,
      'amount_inr': amountInr,
      'billing_interval': billingInterval,
    });

    final res = await _send((h) => _client.post(uri, headers: h, body: body))
        .timeout(const Duration(seconds: 25));
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final bool verified = data['is_verified'] == true;

      _activeSubscription = UserSubscriptionModel(
        id: data['subscription_id']?.toString() ?? 'sub-${DateTime.now().millisecondsSinceEpoch}',
        userId: _auth.currentUser?.id ?? 'usr-current',
        planCode: planCode,
        planName: planName,
        priceInr: amountInr,
        status: verified ? 'active' : 'pending_verification',
        startDate: DateTime.now(),
        endDate: DateTime.now().add(Duration(days: billingInterval == 'yearly' ? 365 : 30)),
        autoRenew: verified,
      );

      _recordTransaction(
        orderId: orderId,
        paymentId: paymentId,
        amountInr: amountInr,
        purpose: '$planName Membership',
        gatewayProvider: 'razorpay',
        status: data['status']?.toString() ?? (verified ? 'captured' : 'pending_verification'),
      );

      return data;
    }
    String detail = 'Verification rejected by server (HTTP ${res.statusCode})';
    try {
      final err = jsonDecode(res.body);
      if (err is Map && err['detail'] != null) {
        detail = err['detail'].toString();
      }
    } catch (_) {}
    throw Exception(detail);
  }

  /// Fetch supported payment gateway readiness (Razorpay & Paytm)
  Future<List<Map<String, dynamic>>> getPaymentProviders() async {
    final uri = Uri.parse('$_baseUrl/payments/providers');
    final res = await _send((h) => _client.get(uri, headers: h))
        .timeout(const Duration(seconds: 25));
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      return List<Map<String, dynamic>>.from(data['providers'] ?? const []);
    }
    return const [];
  }

  /// 4b. Initiate Paytm Subscription Payment Order
  /// Integrates with: POST /api/v1/payments/paytm/initiate
  Future<Map<String, dynamic>> initiatePaytmPayment({
    required String planCode,
    required double amountInr,
    required String billingInterval,
    String channelId = 'WAP',
  }) async {
    final uri = Uri.parse('$_baseUrl/payments/paytm/initiate');
    final body = jsonEncode({
      'plan_code': planCode,
      'amount_inr': amountInr,
      'currency': 'INR',
      'billing_interval': billingInterval,
      'channel_id': channelId,
    });

    final res = await _send((h) => _client.post(uri, headers: h, body: body))
        .timeout(const Duration(seconds: 25));
    if (res.statusCode >= 200 && res.statusCode < 300) {
      return jsonDecode(res.body) as Map<String, dynamic>;
    }
    String detail = 'Paytm initiation rejected (HTTP ${res.statusCode})';
    try {
      final decoded = jsonDecode(res.body);
      if (decoded is Map && decoded['detail'] != null) {
        detail = decoded['detail'].toString();
      }
    } catch (_) {}
    throw Exception(detail);
  }

  /// 4c. Server-Side Paytm Status Verification & Subscription Activation
  /// Integrates with: POST /api/v1/payments/paytm/verify
  Future<Map<String, dynamic>> verifyPaytmPayment({
    required String orderId,
    required String planCode,
    required String planName,
    required double amountInr,
    String billingInterval = 'yearly',
    Map<String, dynamic>? callbackPayload,
  }) async {
    final uri = Uri.parse('$_baseUrl/payments/paytm/verify');
    final body = jsonEncode({
      'order_id': orderId,
      'plan_code': planCode,
      'amount_inr': amountInr,
      'billing_interval': billingInterval,
      if (callbackPayload != null && callbackPayload.isNotEmpty)
        'callback_payload': callbackPayload,
    });

    final res = await _send((h) => _client.post(uri, headers: h, body: body))
        .timeout(const Duration(seconds: 25));
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final bool verified = data['is_verified'] == true && data['status'] == 'captured';
      final String resolvedStatus = data['status']?.toString() ?? 'pending_verification';

      if (verified) {
        _activeSubscription = UserSubscriptionModel(
          id: data['subscription_id']?.toString() ?? 'sub-${DateTime.now().millisecondsSinceEpoch}',
          userId: _auth.currentUser?.id ?? 'usr-current',
          planCode: planCode,
          planName: planName,
          priceInr: amountInr,
          status: 'active',
          providerName: 'paytm',
          billingInterval: billingInterval,
          startDate: DateTime.now(),
          endDate: data['end_date'] != null
              ? (DateTime.tryParse(data['end_date'].toString()) ??
                  DateTime.now().add(Duration(days: billingInterval == 'yearly' ? 365 : 30)))
              : DateTime.now().add(Duration(days: billingInterval == 'yearly' ? 365 : 30)),
          autoRenew: true,
        );
      }

      _recordTransaction(
        orderId: orderId,
        paymentId: data['payment_id']?.toString() ?? '',
        amountInr: amountInr,
        purpose: '$planName Membership',
        gatewayProvider: 'paytm',
        paymentMethod: data['payment_method']?.toString(),
        status: resolvedStatus,
      );
      return data;
    }

    String detail = 'Paytm verification rejected by server (HTTP ${res.statusCode})';
    try {
      final err = jsonDecode(res.body);
      if (err is Map && err['detail'] != null) {
        detail = err['detail'].toString();
      }
    } catch (_) {}
    throw Exception(detail);
  }

  /// Refresh active subscription entitlement from backend
  /// Integrates with: GET /api/v1/subscriptions/entitlement & /current
  Future<Map<String, dynamic>> checkEntitlement() async {
    final uri = Uri.parse('$_baseUrl/subscriptions/entitlement');
    final res = await _send((h) => _client.get(uri, headers: h))
        .timeout(const Duration(seconds: 25));
    try {
      await getCurrentSubscription();
    } catch (_) {}
    if (res.statusCode >= 200 && res.statusCode < 300) {
      return jsonDecode(res.body) as Map<String, dynamic>;
    }
    return {'entitled': false};
  }

  /// 5. Cancel active subscription
  /// Integrates with: POST /api/v1/subscriptions/cancel
  /// Throws on HTTP failure or network timeout; never fakes local cancellation.
  Future<bool> cancelSubscription({required String subscriptionId, String? reason}) async {
    final uri = Uri.parse('$_baseUrl/subscriptions/cancel');
    final body = jsonEncode({
      'subscription_id': subscriptionId,
      if (reason != null && reason.isNotEmpty) 'reason': reason,
    });
    final res = await _send((h) => _client.post(uri, headers: h, body: body))
        .timeout(const Duration(seconds: 25));
    if (res.statusCode >= 200 && res.statusCode < 300) {
      _activeSubscription = UserSubscriptionModel(
        id: _activeSubscription.id,
        userId: _activeSubscription.userId,
        planCode: _activeSubscription.planCode,
        planName: _activeSubscription.planName,
        priceInr: _activeSubscription.priceInr,
        status: 'cancelled',
        startDate: _activeSubscription.startDate,
        endDate: _activeSubscription.endDate,
        autoRenew: false,
        features: _activeSubscription.features,
      );
      return true;
    }

    String detail = 'Failed to cancel subscription (HTTP ${res.statusCode})';
    try {
      final decoded = jsonDecode(res.body);
      if (decoded is Map && decoded['detail'] != null) {
        detail = decoded['detail'].toString();
      }
    } catch (_) {}
    throw Exception(detail);
  }

  /// 5b. Toggle auto-renew setting for an active subscription
  /// Integrates with: PATCH /api/v1/subscriptions/auto-renew
  Future<bool> updateAutoRenew({
    required String subscriptionId,
    required bool autoRenew,
  }) async {
    final uri = Uri.parse('$_baseUrl/subscriptions/auto-renew');
    final body = jsonEncode({
      'subscription_id': subscriptionId,
      'auto_renew': autoRenew,
    });
    final res = await _send(
      (h) => _client.post(uri, headers: h, body: body),
    ).timeout(const Duration(seconds: 25));
    if (res.statusCode >= 200 && res.statusCode < 300) {
      _activeSubscription = UserSubscriptionModel(
        id: _activeSubscription.id,
        userId: _activeSubscription.userId,
        planCode: _activeSubscription.planCode,
        planName: _activeSubscription.planName,
        priceInr: _activeSubscription.priceInr,
        status: _activeSubscription.status,
        startDate: _activeSubscription.startDate,
        endDate: _activeSubscription.endDate,
        autoRenew: autoRenew,
        features: _activeSubscription.features,
      );
      return true;
    }

    String detail = 'Failed to update auto-renew (HTTP ${res.statusCode})';
    try {
      final decoded = jsonDecode(res.body);
      if (decoded is Map && decoded['detail'] != null) {
        detail = decoded['detail'].toString();
      }
    } catch (_) {}
    throw Exception(detail);
  }

  /// 6. Fetch transaction history
  /// Integrates with: GET /api/v1/payments/history
  Future<List<PaymentTransactionModel>> getTransactionHistory() async {
    final uri = Uri.parse('$_baseUrl/payments/history');
    final res = await _send((h) => _client.get(uri, headers: h))
        .timeout(const Duration(seconds: 25));
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final data = jsonDecode(res.body);
      final list = (data['transactions'] ?? data['data'] ?? data) as List;
      _transactions = list
          .map((item) => PaymentTransactionModel.fromMap(item as Map<String, dynamic>))
          .toList();
      return List.unmodifiable(_transactions);
    }
    String detail = 'Failed to fetch transaction history (HTTP ${res.statusCode})';
    try {
      final decoded = jsonDecode(res.body);
      if (decoded is Map && decoded['detail'] != null) {
        detail = decoded['detail'].toString();
      }
    } catch (_) {}
    throw Exception(detail);
  }

  void _recordTransaction({
    required String orderId,
    required String paymentId,
    required double amountInr,
    required String purpose,
    required String status,
    String gatewayProvider = 'razorpay',
    String? paymentMethod,
  }) {
    _transactions.insert(
      0,
      PaymentTransactionModel(
        id: 'pay-tx-${DateTime.now().millisecondsSinceEpoch}',
        orderId: orderId,
        paymentId: paymentId.isEmpty ? null : paymentId,
        amountInr: amountInr,
        purpose: purpose,
        gatewayProvider: gatewayProvider,
        paymentMethod: paymentMethod,
        status: status,
        createdAt: DateTime.now(),
        receiptUrl: null,
      ),
    );
  }
}
