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

  @visibleForTesting
  http.Client? testHttpClient;

  String get _baseUrl => _api.baseUrl;

  /// Headers with Authorization token for authenticated API calls.
  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        if (_api.baseUrl.isNotEmpty) ...(_authHeader),
      };

  Map<String, String> get _authHeader {
    final token = AuthApiService().accessToken;
    if (token != null && token.isNotEmpty) {
      return {'Authorization': 'Bearer $token'};
    }
    return {};
  }

  Future<http.Response> _get(Uri uri) {
    return (testHttpClient != null
            ? testHttpClient!.get(uri, headers: _headers)
            : http.get(uri, headers: _headers))
        .timeout(const Duration(seconds: 5));
  }

  Future<http.Response> _post(Uri uri, Map<String, dynamic> payload) {
    final body = jsonEncode(payload);
    return (testHttpClient != null
            ? testHttpClient!.post(uri, headers: _headers, body: body)
            : http.post(uri, headers: _headers, body: body))
        .timeout(const Duration(seconds: 5));
  }

  UserSubscriptionModel _activeSubscription = UserSubscriptionModel.empty();
  List<PaymentTransactionModel> _transactions = [];

  UserSubscriptionModel get currentSubscription => _activeSubscription;
  List<PaymentTransactionModel> get transactions => List.unmodifiable(_transactions);

  /// 1. Fetch available membership plans from backend
  Future<List<SubscriptionPlanModel>> getPlans() async {
    try {
      final uri = Uri.parse('$_baseUrl/subscriptions/plans');
      final res = await _get(uri);
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final data = jsonDecode(res.body);
        final list = (data['plans'] ?? data['data'] ?? data) as List;
        return list.map((item) => SubscriptionPlanModel.fromMap(item as Map<String, dynamic>)).toList();
      }
      throw Exception('Failed to load subscription plans (HTTP ${res.statusCode})');
    } catch (e) {
      debugPrint('[SubscriptionService] getPlans error: $e');
      rethrow;
    }
  }

  /// 2. Fetch current subscription for user
  Future<UserSubscriptionModel> getCurrentSubscription() async {
    final uri = Uri.parse('$_baseUrl/subscriptions/current');
    final res = await _get(uri);
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      _activeSubscription = UserSubscriptionModel.fromMap(data);
      return _activeSubscription;
    }
    throw Exception('Failed to load subscription status (HTTP ${res.statusCode})');
  }

  /// 3. Create payment order on backend (POST /api/v1/payments/create-order)
  Future<Map<String, dynamic>> createPaymentOrder({
    required String planCode,
    required double amountInr,
    required String billingInterval,
  }) async {
    final uri = Uri.parse('$_baseUrl/payments/create-order');
    final res = await _post(uri, {
      'plan_code': planCode,
      'amount_inr': amountInr,
      'currency': 'INR',
      'billing_interval': billingInterval,
      'purpose': 'subscription',
    });
    if (res.statusCode >= 200 && res.statusCode < 300) {
      return jsonDecode(res.body) as Map<String, dynamic>;
    }
    final err = _extractDetail(res.body) ?? 'Order creation rejected (HTTP ${res.statusCode})';
    throw Exception(err);
  }

  /// 4. Server-Side Signature Verification & Subscription Activation (POST /api/v1/payments/verify)
  /// NEVER activates subscriptions from client callbacks or unverified/mock responses.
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
    final res = await _post(uri, {
      'razorpay_order_id': orderId,
      'razorpay_payment_id': paymentId,
      'razorpay_signature': signature,
      'plan_code': planCode,
      'amount_inr': amountInr,
      'billing_interval': billingInterval,
    });

    if (res.statusCode >= 200 && res.statusCode < 300) {
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      if (data['is_verified'] == true && data['status'] == 'captured') {
        try {
          await getCurrentSubscription();
        } catch (_) {}
      }
      return data;
    }

    final err = _extractDetail(res.body) ?? 'Verification rejected by server (HTTP ${res.statusCode})';
    throw Exception(err);
  }

  /// 5. Cancel active subscription
  Future<bool> cancelSubscription({required String subscriptionId, String? reason}) async {
    final uri = Uri.parse('$_baseUrl/subscriptions/cancel');
    final res = await _post(uri, {
      'subscription_id': subscriptionId,
      if (reason != null) 'reason': reason,
    });
    if (res.statusCode >= 200 && res.statusCode < 300) {
      try {
        await getCurrentSubscription();
      } catch (_) {}
      return true;
    }
    final err = _extractDetail(res.body) ?? 'Cancel rejected (HTTP ${res.statusCode})';
    throw Exception(err);
  }

  /// 6. Toggle auto-renew on active subscription
  Future<bool> updateAutoRenew({required String subscriptionId, required bool autoRenew}) async {
    final uri = Uri.parse('$_baseUrl/subscriptions/auto-renew');
    final res = await _post(uri, {
      'subscription_id': subscriptionId,
      'auto_renew': autoRenew,
    });
    if (res.statusCode >= 200 && res.statusCode < 300) {
      try {
        await getCurrentSubscription();
      } catch (_) {}
      return true;
    }
    final err = _extractDetail(res.body) ?? 'Auto-renew update failed (HTTP ${res.statusCode})';
    throw Exception(err);
  }

  /// 7. Fetch persisted transaction history from backend
  Future<List<PaymentTransactionModel>> getTransactionHistory() async {
    final uri = Uri.parse('$_baseUrl/payments/history');
    final res = await _get(uri);
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final data = jsonDecode(res.body);
      final list = (data['transactions'] ?? data['data'] ?? data) as List;
      _transactions = list
          .map((item) => PaymentTransactionModel.fromMap(item as Map<String, dynamic>))
          .toList();
      return _transactions;
    }
    throw Exception('Failed to load payment history (HTTP ${res.statusCode})');
  }

  String? _extractDetail(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) {
        return decoded['detail']?.toString() ?? decoded['message']?.toString();
      }
    } catch (_) {}
    return null;
  }
}
