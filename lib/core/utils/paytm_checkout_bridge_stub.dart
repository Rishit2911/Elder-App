import 'paytm_checkout_bridge.dart';

/// Native/desktop fallback when the optional native Paytm SDK is not bundled.
/// Never fabricates a successful payment; guides the user cleanly.
Future<PaytmCheckoutPlatformResult> launchPaytmPlatformCheckout({
  required String mid,
  required String orderId,
  required String amount,
  required String txnToken,
  required String callbackUrl,
  required bool isStaging,
  required String checkoutHost,
  bool restrictAppInvoke = false,
}) async {
  return const PaytmCheckoutPlatformResult(
    outcome: PaytmCheckoutOutcome.failed,
    errorCode: 'PAYTM_MOBILE_SDK_UNAVAILABLE',
    errorMessage:
        'Paytm native mobile SDK is not enabled in this APK build. Please use the web app or another payment option.',
  );
}
