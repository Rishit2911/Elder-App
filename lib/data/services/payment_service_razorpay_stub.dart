// Stub implementation when razorpay_flutter is not available
// This allows the app to build without the Razorpay package
class Razorpay {
  static const int EVENT_PAYMENT_SUCCESS = 1;
  static const int EVENT_PAYMENT_ERROR = 2;
  static const int EVENT_EXTERNAL_WALLET = 3;
  static const int PAYMENT_CANCELLED = -1;

  void on(int event, dynamic handler) {}
  void open(Map<String, dynamic> options) {}
  void clear() {}
}

class PaymentSuccessResponse {
  final String? orderId;
  final String? paymentId;
  final String? signature;

  PaymentSuccessResponse({this.orderId, this.paymentId, this.signature});
}

class PaymentFailureResponse {
  final int? code;
  final String? message;

  PaymentFailureResponse({this.code, this.message});
}

class ExternalWalletResponse {
  final String walletName;

  ExternalWalletResponse({required this.walletName});
}