import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;
import 'paytm_checkout_bridge.dart';

Future<void> _ensurePaytmCheckoutScriptLoaded(String scriptUrl) async {
  final existing = web.document.querySelector('script[src="$scriptUrl"]');
  if (existing != null) return;

  final completer = Completer<void>();
  final script = web.document.createElement('script') as web.HTMLScriptElement;
  script.type = 'application/javascript';
  script.src = scriptUrl;
  script.crossOrigin = 'anonymous';
  script.onLoad.first.then((_) {
    if (!completer.isCompleted) completer.complete();
  });
  script.onError.first.then((_) {
    if (!completer.isCompleted) {
      completer.completeError(Exception('Failed to load Paytm JS Checkout script.'));
    }
  });
  web.document.head?.appendChild(script);
  await completer.future.timeout(const Duration(seconds: 12));
}

Map<String, dynamic> _jsObjectToDartMap(JSAny? value) {
  if (value == null) return const {};
  final obj = value.dartify();
  if (obj is Map) {
    return obj.map((k, v) => MapEntry(k.toString(), v));
  }
  return const {};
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
}) async {
  final cleanHost = checkoutHost.replaceFirst(RegExp(r'/+$'), '');
  final scriptUrl = '$cleanHost/merchantpgpui/checkoutjs/merchants/$mid.js';

  try {
    await _ensurePaytmCheckoutScriptLoaded(scriptUrl);
  } catch (e) {
    return PaytmCheckoutPlatformResult(
      outcome: PaytmCheckoutOutcome.failed,
      errorCode: 'WEB_SCRIPT_ERR',
      errorMessage: 'Unable to load Paytm Web Checkout: $e',
    );
  }

  final completer = Completer<PaytmCheckoutPlatformResult>();
  final paytmGlobal = web.window.getProperty<JSAny?>('Paytm'.toJS);
  if (paytmGlobal == null) {
    return const PaytmCheckoutPlatformResult(
      outcome: PaytmCheckoutOutcome.failed,
      errorCode: 'WEB_SDK_UNAVAILABLE',
      errorMessage: 'Paytm CheckoutJS global did not initialize.',
    );
  }

  final checkoutJs = (paytmGlobal as JSObject).getProperty<JSObject?>('CheckoutJS'.toJS);
  if (checkoutJs == null) {
    return const PaytmCheckoutPlatformResult(
      outcome: PaytmCheckoutOutcome.failed,
      errorCode: 'WEB_SDK_UNAVAILABLE',
      errorMessage: 'Paytm.CheckoutJS is unavailable on this browser.',
    );
  }

  void onTransactionStatus(JSAny? data) {
    if (completer.isCompleted) return;
    final payload = _jsObjectToDartMap(data);
    final status = (payload['STATUS'] ?? '').toString().toUpperCase();
    if (status == 'TXN_FAILURE') {
      completer.complete(
        PaytmCheckoutPlatformResult(
          outcome: PaytmCheckoutOutcome.failed,
          callbackPayload: payload,
          errorCode: payload['RESPCODE']?.toString() ?? 'TXN_FAILURE',
          errorMessage: payload['RESPMSG']?.toString() ?? 'Paytm Web transaction failed.',
        ),
      );
    } else {
      completer.complete(
        PaytmCheckoutPlatformResult(
          outcome: PaytmCheckoutOutcome.completed,
          callbackPayload: payload,
        ),
      );
    }
  }

  void onNotifyMerchant(JSAny? eventName, JSAny? data) {
    if (completer.isCompleted) return;
    final eventStr = eventName?.dartify()?.toString() ?? '';
    if (eventStr == 'APP_CLOSED') {
      completer.complete(
        const PaytmCheckoutPlatformResult(
          outcome: PaytmCheckoutOutcome.cancelled,
          errorCode: 'APP_CLOSED',
          errorMessage: 'Paytm checkout popup closed by user.',
        ),
      );
    }
  }

  final config = <String, Object?>{
    'root': '',
    'flow': 'DEFAULT',
    'data': <String, Object?>{
      'orderId': orderId,
      'token': txnToken,
      'tokenType': 'TXN_TOKEN',
      'amount': amount,
    },
    'handler': <String, Object?>{
      'transactionStatus': onTransactionStatus.toJS,
      'notifyMerchant': onNotifyMerchant.toJS,
    },
  }.jsify();

  void initAndInvoke() {
    try {
      final initPromise = checkoutJs.callMethod<JSPromise<JSAny?>>('init'.toJS, config);
      initPromise.toDart.then((_) {
        checkoutJs.callMethod<JSAny?>('invoke'.toJS);
      }).catchError((err) {
        if (!completer.isCompleted) {
          completer.complete(
            PaytmCheckoutPlatformResult(
              outcome: PaytmCheckoutOutcome.failed,
              errorCode: 'WEB_INIT_ERR',
              errorMessage: 'Paytm CheckoutJS initialization error: $err',
            ),
          );
        }
      });
    } catch (e) {
      if (!completer.isCompleted) {
        completer.complete(
          PaytmCheckoutPlatformResult(
            outcome: PaytmCheckoutOutcome.failed,
            errorCode: 'WEB_INVOKE_ERR',
            errorMessage: 'Paytm CheckoutJS invocation failed: $e',
          ),
        );
      }
    }
  }

  try {
    checkoutJs.callMethod<JSAny?>('onLoad'.toJS, initAndInvoke.toJS);
  } catch (_) {
    initAndInvoke();
  }

  return completer.future.timeout(
    const Duration(minutes: 5),
    onTimeout: () => const PaytmCheckoutPlatformResult(
      outcome: PaytmCheckoutOutcome.failed,
      errorCode: 'WEB_TIMEOUT',
      errorMessage: 'Paytm checkout timed out.',
    ),
  );
}
