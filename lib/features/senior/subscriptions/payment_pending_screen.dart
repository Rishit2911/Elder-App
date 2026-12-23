import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';
import '../../../data/models/subscription_model.dart';
import '../../../data/services/subscription_service.dart';
import 'payment_failure_screen.dart';
import 'payment_success_screen.dart';
import 'subscription_management_screen.dart';

class PaymentPendingScreen extends StatefulWidget {
  final SubscriptionPlanModel plan;
  final bool isYearly;
  final double amountPaid;
  final String orderId;
  final String gatewayName;
  final String? statusMessage;
  final SubscriptionService? subscriptionService;

  const PaymentPendingScreen({
    super.key,
    required this.plan,
    required this.isYearly,
    required this.amountPaid,
    required this.orderId,
    this.gatewayName = 'Paytm',
    this.statusMessage,
    this.subscriptionService,
  });

  @override
  State<PaymentPendingScreen> createState() => _PaymentPendingScreenState();
}

class _PaymentPendingScreenState extends State<PaymentPendingScreen> {
  late final SubscriptionService _subscriptionService;
  bool _isChecking = false;

  @override
  void initState() {
    super.initState();
    _subscriptionService = widget.subscriptionService ?? SubscriptionService();
  }

  Future<void> _recheckStatus() async {
    if (_isChecking) return;
    setState(() => _isChecking = true);

    try {
      final res = await _subscriptionService.verifyPaytmPayment(
        orderId: widget.orderId,
        planCode: widget.plan.planCode,
        planName: widget.plan.name,
        amountInr: widget.amountPaid,
        billingInterval: widget.isYearly ? 'yearly' : 'monthly',
      );

      if (!mounted) return;
      setState(() => _isChecking = false);

      if (res['is_verified'] == true && res['status'] == 'captured') {
        await _subscriptionService.checkEntitlement();
        if (!mounted) return;
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (_) => PaymentSuccessScreen(
              planName: widget.plan.name,
              amountPaid: widget.amountPaid,
              orderId: widget.orderId,
              paymentId: res['payment_id']?.toString() ?? '',
              gatewayName: widget.gatewayName,
              verificationNote: res['message']?.toString(),
            ),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              res['message']?.toString() ??
                  'Still pending verification from ${widget.gatewayName}. Please check again shortly.',
            ),
            backgroundColor: AppColors.warmAmber,
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isChecking = false);
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => PaymentFailureScreen(
            errorCode: 'VERIFY_FAIL',
            errorMessage: e.toString().replaceFirst('Exception: ', ''),
            plan: widget.plan,
            isYearly: widget.isYearly,
            gatewayName: widget.gatewayName,
            retryGateway: widget.gatewayName.toLowerCase(),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const SizedBox(height: 20),
              Container(
                width: 100,
                height: 100,
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF3C7),
                  shape: BoxShape.circle,
                  border: Border.all(color: AppColors.warmAmber, width: 4),
                ),
                child: const Center(
                  child: Icon(
                    Icons.hourglass_top_rounded,
                    color: AppColors.warmAmber,
                    size: 54,
                  ),
                ),
              ),
              const SizedBox(height: 24),
              const Text(
                'Payment Verification Pending',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 23,
                  fontWeight: FontWeight.w900,
                  color: AppColors.navy,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                widget.statusMessage ??
                    'Your ${widget.gatewayName} transaction is awaiting server confirmation from your bank or UPI provider. '
                    'Your subscription will activate automatically once confirmed.',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 14, color: AppColors.textSecondary, height: 1.45),
              ),
              const SizedBox(height: 24),
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: AppColors.cardBorder),
                ),
                child: Column(
                  children: [
                    _row('Plan', widget.plan.name),
                    const Divider(height: 20, color: AppColors.divider),
                    _row('Amount', '₹${widget.amountPaid.toStringAsFixed(2)} (INR)'),
                    const Divider(height: 20, color: AppColors.divider),
                    _row('Payment Gateway', widget.gatewayName),
                    const Divider(height: 20, color: AppColors.divider),
                    _row('${widget.gatewayName} Order ID', widget.orderId),
                    const Divider(height: 20, color: AppColors.divider),
                    _row('Status', 'PENDING VERIFICATION', color: AppColors.warmAmber),
                  ],
                ),
              ),
              const SizedBox(height: 28),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primaryBlue,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  ),
                  onPressed: _isChecking ? null : _recheckStatus,
                  icon: _isChecking
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.sync_rounded),
                  label: Text(
                    _isChecking ? 'Checking with Server...' : 'Verify Status Now',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.primaryBlue,
                    side: const BorderSide(color: AppColors.primaryBlue),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  ),
                  onPressed: () {
                    Navigator.pushReplacement(
                      context,
                      MaterialPageRoute(builder: (_) => const SubscriptionManagementScreen()),
                    );
                  },
                  child: const Text(
                    'Go to Subscription Management',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(String label, String value, {Color? color}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: const TextStyle(fontSize: 13.5, color: AppColors.textSecondary, fontWeight: FontWeight.w500)),
        const SizedBox(width: 12),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: color ?? AppColors.navy),
          ),
        ),
      ],
    );
  }
}
