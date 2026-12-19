import 'package:flutter/services.dart';
import 'package:paytmpayments_allinonesdk/paytmpayments_allinonesdk.dart';
import 'paytm_checkout_bridge.dart';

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
  try {
    final sdk = PaytmPaymentsAllinonesdk();
    final response = await sdk.startTransaction(
      mid,
      orderId,
      amount,
      txnToken,
      callbackUrl,
      isStaging,
      restrictAppInvoke,
    );

    final mapped = <String, dynamic>{};
    if (response != null) {
      response.forEach((k, v) {
        if (k != null && v != null) {
          mapped[k.toString()] = v.toString();
        }
      });
    }

    final status = (mapped['STATUS'] ?? '').toString().toUpperCase();
    final respCode = (mapped['RESPCODE'] ?? '').toString();
    final respMsg = (mapped['RESPMSG'] ?? '').toString();
    if (respCode == '141' || respMsg.toLowerCase().contains('cancel')) {
      return PaytmCheckoutPlatformResult(
        outcome: PaytmCheckoutOutcome.cancelled,
        callbackPayload: mapped,
        errorCode: respCode.isEmpty ? 'CANCELLED' : respCode,
        errorMessage: respMsg.isEmpty ? 'Payment cancelled by user.' : respMsg,
      );
    }
    if (status == 'TXN_FAILURE') {
      return PaytmCheckoutPlatformResult(
        outcome: PaytmCheckoutOutcome.failed,
        callbackPayload: mapped,
        errorCode: respCode.isEmpty ? 'TXN_FAILURE' : respCode,
        errorMessage: respMsg.isEmpty ? 'Paytm transaction failed.' : respMsg,
      );
    }

    return PaytmCheckoutPlatformResult(
      outcome: PaytmCheckoutOutcome.completed,
      callbackPayload: mapped,
    );
  } on PlatformException catch (e) {
    final msg = e.message ?? e.details?.toString() ?? 'Paytm checkout failed';
    if (msg.toLowerCase().contains('cancel') || msg.toLowerCase().contains('back pressed')) {
      return PaytmCheckoutPlatformResult(
        outcome: PaytmCheckoutOutcome.cancelled,
        errorCode: e.code,
        errorMessage: msg,
      );
    }
    return PaytmCheckoutPlatformResult(
      outcome: PaytmCheckoutOutcome.failed,
      errorCode: e.code,
      errorMessage: msg,
    );
  } catch (e) {
    return PaytmCheckoutPlatformResult(
      outcome: PaytmCheckoutOutcome.failed,
      errorCode: 'PAYTM_SDK_ERR',
      errorMessage: e.toString(),
    );
  }
}
