import 'paytm_checkout_bridge_stub.dart'
    if (dart.library.js_interop) 'paytm_checkout_bridge_web.dart' as impl;

enum PaytmCheckoutOutcome {
  completed,
  cancelled,
  failed,
}

class PaytmCheckoutPlatformResult {
  final PaytmCheckoutOutcome outcome;
  final Map<String, dynamic> callbackPayload;
  final String? errorCode;
  final String? errorMessage;

  const PaytmCheckoutPlatformResult({
    required this.outcome,
    this.callbackPayload = const {},
    this.errorCode,
    this.errorMessage,
  });
}

Future<PaytmCheckoutPlatformResult> launchPaytmPlatformCheckout({
  required String mid,
  required String orderId,
  required String amount,
  required String txnToken,
  required String callbackUrl,
  required bool isStaging,
  required String checkoutHost,
  bool restrictAppInvoke = false,
}) {
  return impl.launchPaytmPlatformCheckout(
    mid: mid,
    orderId: orderId,
    amount: amount,
    txnToken: txnToken,
    callbackUrl: callbackUrl,
    isStaging: isStaging,
    checkoutHost: checkoutHost,
    restrictAppInvoke: restrictAppInvoke,
  );
}
