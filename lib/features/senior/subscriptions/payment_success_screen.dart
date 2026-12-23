import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../../core/theme/app_colors.dart';
import 'subscription_management_screen.dart';

class PaymentSuccessScreen extends StatelessWidget {
  final String planName;
  final double amountPaid;
  final String orderId;
  final String paymentId;
  final String gatewayName;
  final String? verificationNote;

  const PaymentSuccessScreen({
    super.key,
    required this.planName,
    required this.amountPaid,
    required this.orderId,
    required this.paymentId,
    this.gatewayName = 'Razorpay',
    this.verificationNote,
  });

  @override
  Widget build(BuildContext context) {
    final dateStr = DateFormat('dd MMM yyyy, hh:mm a').format(DateTime.now());

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const SizedBox(height: 20),

              // Animated Success Icon Badge
              Container(
                width: 100,
                height: 100,
                decoration: BoxDecoration(
                  color: AppColors.mintBg,
                  shape: BoxShape.circle,
                  border: Border.all(color: AppColors.mintGreen, width: 4),
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.mintGreen.withAlpha(50),
                      blurRadius: 20,
                      spreadRadius: 4,
                    ),
                  ],
                ),
                child: const Center(
                  child: Icon(
                    Icons.check_rounded,
                    color: AppColors.mintGreen,
                    size: 60,
                  ),
                ),
              ),

              const SizedBox(height: 24),

              const Text(
                'Payment Verified & Successful!',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w900,
                  color: AppColors.navy,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Your $planName has been activated.',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 15, color: AppColors.textSecondary),
              ),

              const SizedBox(height: 28),

              // Transaction Receipt Card
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: AppColors.cardBorder),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withAlpha(8),
                      blurRadius: 10,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: Column(
                  children: [
                    _buildReceiptRow('Amount Paid', '₹${amountPaid.toStringAsFixed(2)} (INR)', isHighlight: true),
                    const Divider(height: 20, color: AppColors.divider),
                    _buildReceiptRow('Plan Activated', planName),
                    const Divider(height: 20, color: AppColors.divider),
                    _buildReceiptRow('Payment Gateway', gatewayName),
                    const Divider(height: 20, color: AppColors.divider),
                    _buildReceiptRow('$gatewayName Order ID', orderId),
                    const Divider(height: 20, color: AppColors.divider),
                    _buildReceiptRow('Payment Reference', paymentId),
                    const Divider(height: 20, color: AppColors.divider),
                    _buildReceiptRow('Timestamp', dateStr),
                    const Divider(height: 20, color: AppColors.divider),
                    _buildReceiptRow('Status', 'VERIFIED & ACTIVE', valueColor: AppColors.mintGreen),
                  ],
                ),
              ),

              if (verificationNote != null) ...[
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.primaryLight,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(
                    verificationNote!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 12, color: AppColors.primaryDark),
                  ),
                ),
              ],

              const SizedBox(height: 32),

              // Actions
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
                    // Navigate to Dashboard
                    Navigator.of(context).popUntil((route) => route.isFirst);
                  },
                  icon: const Icon(Icons.home_rounded),
                  label: const Text(
                    'Return to Dashboard',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                  ),
                ),
              ),

              const SizedBox(height: 12),

              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.navy,
                    side: const BorderSide(color: AppColors.cardBorder),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  ),
                  onPressed: () {
                    Navigator.pushReplacement(
                      context,
                      MaterialPageRoute(builder: (_) => const SubscriptionManagementScreen()),
                    );
                  },
                  icon: const Icon(Icons.manage_accounts_rounded),
                  label: const Text(
                    'View Membership Details',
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

  Widget _buildReceiptRow(String label, String value, {bool isHighlight = false, Color? valueColor}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 13.5, color: AppColors.textSecondary, fontWeight: FontWeight.w500),
        ),
        Text(
          value,
          style: TextStyle(
            fontSize: isHighlight ? 17 : 13.5,
            fontWeight: isHighlight ? FontWeight.w900 : FontWeight.w700,
            color: valueColor ?? (isHighlight ? AppColors.primaryBlue : AppColors.navy),
          ),
        ),
      ],
    );
  }
}
