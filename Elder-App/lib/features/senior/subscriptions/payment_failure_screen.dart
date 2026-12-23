import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';
import '../../../data/models/subscription_model.dart';
import 'payment_checkout_screen.dart';

class PaymentFailureScreen extends StatelessWidget {
  final String errorCode;
  final String errorMessage;
  final SubscriptionPlanModel plan;
  final bool isYearly;
  final String gatewayName;
  final String retryGateway;

  const PaymentFailureScreen({
    super.key,
    required this.errorCode,
    required this.errorMessage,
    required this.plan,
    required this.isYearly,
    this.gatewayName = 'Razorpay',
    this.retryGateway = 'razorpay',
  });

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

              // Failure Red Alert Badge
              Container(
                width: 100,
                height: 100,
                decoration: BoxDecoration(
                  color: AppColors.coralLight,
                  shape: BoxShape.circle,
                  border: Border.all(color: AppColors.coralRed, width: 4),
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.coralRed.withAlpha(50),
                      blurRadius: 20,
                      spreadRadius: 4,
                    ),
                  ],
                ),
                child: const Center(
                  child: Icon(
                    Icons.close_rounded,
                    color: AppColors.coralRed,
                    size: 60,
                  ),
                ),
              ),

              const SizedBox(height: 24),

              const Text(
                'Payment Incomplete',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w900,
                  color: AppColors.navy,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'We were unable to complete your transaction with $gatewayName. '
                'No money was deducted from your account. If deducted, it will be refunded within 3-5 business days.',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 14, color: AppColors.textSecondary, height: 1.4),
              ),

              const SizedBox(height: 28),

              // Error Breakdown Card
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: AppColors.cardBorder),
                ),
                child: Column(
                  children: [
                    _buildErrorRow('Plan Selected', plan.name),
                    const Divider(height: 20, color: AppColors.divider),
                    _buildErrorRow('Billing Interval', isYearly ? 'Annual' : 'Monthly'),
                    const Divider(height: 20, color: AppColors.divider),
                    _buildErrorRow('Error Reference', errorCode),
                    const Divider(height: 20, color: AppColors.divider),
                    _buildErrorRow('Reason', errorMessage, isReason: true),
                  ],
                ),
              ),

              const SizedBox(height: 24),

              // 24x7 Helpdesk Card
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppColors.backgroundWarm,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: const Color(0xFFF3E5C7)),
                ),
                child: const Row(
                  children: [
                    CircleAvatar(
                      backgroundColor: Color(0xFFFFF3CD),
                      child: Icon(Icons.support_agent_rounded, color: Color(0xFFB45309)),
                    ),
                    SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Need Help दादाजी?',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF78350F),
                            ),
                          ),
                          SizedBox(height: 2),
                          Text(
                            'Call our 24x7 Senior Care Helpdesk: 1800-ELDER-SEVA (Toll Free)',
                            style: TextStyle(fontSize: 12.5, color: Color(0xFF92400E)),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 32),

              // Retry Button
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primaryBlue,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  ),
                  onPressed: () {
                    Navigator.pushReplacement(
                      context,
                      MaterialPageRoute(
                        builder: (_) => PaymentCheckoutScreen(
                          selectedPlan: plan,
                          isYearly: isYearly,
                          initialGateway: retryGateway,
                        ),
                      ),
                    );
                  },
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text(
                    'Try Again',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                  ),
                ),
              ),

              const SizedBox(height: 12),

              // Cancel & Exit
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.textSecondary,
                    side: const BorderSide(color: AppColors.cardBorder),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  ),
                  onPressed: () {
                    Navigator.of(context).popUntil((route) => route.isFirst);
                  },
                  child: const Text(
                    'Cancel and Return to Dashboard',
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

  Widget _buildErrorRow(String label, String value, {bool isReason = false}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: isReason ? CrossAxisAlignment.start : CrossAxisAlignment.center,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 13.5, color: AppColors.textSecondary, fontWeight: FontWeight.w500),
        ),
        const SizedBox(width: 14),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: isReason ? AppColors.coralRed : AppColors.navy,
            ),
          ),
        ),
      ],
    );
  }
}
