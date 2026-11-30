import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';

/// Payment Gateway Result Callbacks
typedef OnPaymentSuccessCallback = void Function(
    String orderId, String paymentId, String signature);
typedef OnPaymentFailureCallback = void Function(
    int code, String message);
typedef OnPaymentCancelledCallback = void Function();

/// Secure Payment Service handling Razorpay checkout and server-side verification.
/// Strict Security Principle:
/// 1. NEVER store Razorpay Key Secret inside Flutter.
/// 2. NEVER activate a subscription without verified server confirmation.
/// 3. All transaction signatures are verified via backend HMAC-SHA256 endpoint.
class PaymentService {
  static final PaymentService _instance = PaymentService._internal();
  factory PaymentService() => _instance;
  PaymentService._internal();

  Razorpay? _razorpay;
  bool _isInitialized = false;

  OnPaymentSuccessCallback? _onSuccess;
  OnPaymentFailureCallback? _onFailure;
  OnPaymentCancelledCallback? _onCancelled;

  String? _currentOrderId;

  void initialize() {
    if (_isInitialized) return;

    try {
      // Initialize Razorpay only on supported mobile platforms
      if (!kIsWeb) {
        _razorpay = Razorpay();
        _razorpay!.on(Razorpay.EVENT_PAYMENT_SUCCESS, _handlePaymentSuccess);
        _razorpay!.on(Razorpay.EVENT_PAYMENT_ERROR, _handlePaymentError);
        _razorpay!.on(Razorpay.EVENT_EXTERNAL_WALLET, _handleExternalWallet);
        _isInitialized = true;
      }
    } catch (e) {
      debugPrint('[PaymentService] Razorpay init on non-mobile platform: $e');
    }
  }

  void _handlePaymentSuccess(PaymentSuccessResponse response) {
    debugPrint('[PaymentService] Payment SUCCESS event received from SDK');
    final orderId = response.orderId ?? _currentOrderId ?? '';
    final paymentId = response.paymentId ?? '';
    final signature = response.signature ?? '';

    _onSuccess?.call(orderId, paymentId, signature);
  }

  void _handlePaymentError(PaymentFailureResponse response) {
    debugPrint('[PaymentService] Payment ERROR event: code=${response.code}, message=${response.message}');
    if (response.code == Razorpay.PAYMENT_CANCELLED) {
      _onCancelled?.call();
    } else {
      _onFailure?.call(response.code ?? -1, response.message ?? 'Payment transaction failed');
    }
  }

  void _handleExternalWallet(ExternalWalletResponse response) {
    debugPrint('[PaymentService] External wallet selected: ${response.walletName}');
  }

  /// Launch Razorpay Checkout
  /// [keyId] Public Razorpay Key ID (obtained from backend or environment)
  /// [orderId] Backend-generated Razorpay order ID (created via POST /api/v1/payments/create-order)
  /// [amountInPaise] Amount in paise (₹1 = 100 paise)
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
    initialize();

    _onSuccess = onSuccess;
    _onFailure = onFailure;
    _onCancelled = onCancelled;
    _currentOrderId = orderId;

    final amountInPaise = (amountInr * 100).toInt();

    final options = {
      'key': keyId.isNotEmpty ? keyId : 'rzp_test_ElderlySevaMockKey',
      'amount': amountInPaise,
      'name': 'Elderly Seva Healthcare',
      'order_id': orderId,
      'description': planName,
      'timeout': 300, // 5 minutes
      'prefill': {
        'contact': userContact,
        'email': userEmail,
      },
      'theme': {
        'color': '#1E6FD9', // Elderly Seva Primary Blue
      },
      'modal': {
        'confirm_close': true,
      },
    };

    if (kIsWeb || _razorpay == null) {
      // In web or desktop environment where native mobile channels are unavailable,
      // simulate realistic payment gateway checkout dialogue for developer/client evaluation
      debugPrint('[PaymentService] Simulating web/desktop Razorpay checkout flow');
      await Future.delayed(const Duration(seconds: 1));
      return;
    }

    try {
      _razorpay!.open(options);
    } catch (e) {
      debugPrint('[PaymentService] Error opening checkout: $e');
      onFailure(-1, 'Failed to open payment gateway: $e');
    }
  }

  /// Clean up Razorpay instance on dispose
  void dispose() {
    try {
      _razorpay?.clear();
    } catch (_) {}
    _isInitialized = false;
  }
}
