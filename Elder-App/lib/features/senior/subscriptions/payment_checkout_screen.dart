import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/widgets/circular_sos_button.dart';
import '../../../data/models/subscription_model.dart';
import '../../../data/services/auth_api_service.dart';
import '../../../data/services/payment_service.dart';
import '../../../data/services/subscription_service.dart';
import 'payment_failure_screen.dart';
import 'payment_success_screen.dart';

class PaymentCheckoutScreen extends StatefulWidget {
  final SubscriptionPlanModel selectedPlan;
  final bool isYearly;
  final SubscriptionService? subscriptionService;
  final PaymentService? paymentService;

  const PaymentCheckoutScreen({
    super.key,
    required this.selectedPlan,
    this.isYearly = true,
    this.subscriptionService,
    this.paymentService,
  });

  @override
  State<PaymentCheckoutScreen> createState() => _PaymentCheckoutScreenState();
}

class _PaymentCheckoutScreenState extends State<PaymentCheckoutScreen> {
  late final SubscriptionService _subscriptionService;
  late final PaymentService _paymentService;

  bool _isProcessing = false;
  String _selectedPaymentMethod = 'razorpay_upi';

  double get basePrice =>
      widget.isYearly ? widget.selectedPlan.yearlyPriceInr : widget.selectedPlan.monthlyPriceInr;

  double get gstTaxAmount => double.parse((basePrice * 0.18).toStringAsFixed(2));
  double get totalAmount => double.parse((basePrice + gstTaxAmount).toStringAsFixed(2));

  @override
  void initState() {
    super.initState();
    _subscriptionService = widget.subscriptionService ?? SubscriptionService();
    _paymentService = widget.paymentService ?? PaymentService();
    _paymentService.initialize();
  }

  @override
  void dispose() {
    _paymentService.dispose();
    super.dispose();
  }

  Future<void> _initiateRazorpayPayment() async {
    setState(() => _isProcessing = true);

    try {
      // 1. Create Order via Backend (POST /api/v1/payments/create-order)
      final orderRes = await _subscriptionService.createPaymentOrder(
        planCode: widget.selectedPlan.planCode,
        amountInr: totalAmount,
        billingInterval: widget.isYearly ? 'yearly' : 'monthly',
      );

      final orderId = orderRes['gateway_order_id']?.toString() ?? '';
      final keyId = orderRes['key_id']?.toString() ?? '';
      final isGatewayConfigured = orderRes['razorpay_configured'] == true && keyId.isNotEmpty;

      if (!isGatewayConfigured || orderId.isEmpty) {
        if (!mounted) return;
        setState(() => _isProcessing = false);
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (_) => PaymentFailureScreen(
              errorCode: 'GATEWAY_UNCONFIGURED',
              errorMessage: orderRes['note']?.toString() ??
                  'Live Razorpay credentials are not configured. Payment cannot be completed.',
              plan: widget.selectedPlan,
              isYearly: widget.isYearly,
            ),
          ),
        );
        return;
      }

      final currentUser = AuthApiService().currentUser;

      // 2. Open Razorpay Gateway Checkout (server-verified callback only)
      await _paymentService.openCheckout(
        keyId: keyId,
        orderId: orderId,
        amountInr: (orderRes['total_amount_inr'] as num?)?.toDouble() ?? totalAmount,
        planName: '${widget.selectedPlan.name} (${widget.isYearly ? 'Annual' : 'Monthly'})',
        userEmail: currentUser?.email ?? '',
        userContact: currentUser?.phoneNumber ?? '',
        onSuccess: (verifiedOrderId, paymentId, signature) async {
          await _verifyAndFinalize(
            orderId: verifiedOrderId.isNotEmpty ? verifiedOrderId : orderId,
            paymentId: paymentId,
            signature: signature,
          );
        },
        onFailure: (code, message) {
          if (!mounted) return;
          setState(() => _isProcessing = false);
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(
              builder: (_) => PaymentFailureScreen(
                errorCode: code.toString(),
                errorMessage: message,
                plan: widget.selectedPlan,
                isYearly: widget.isYearly,
              ),
            ),
          );
        },
        onCancelled: () {
          if (!mounted) return;
          setState(() => _isProcessing = false);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Payment checkout was cancelled. No charges were deducted.'),
              backgroundColor: AppColors.coralRed,
              duration: Duration(seconds: 3),
            ),
          );
        },
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isProcessing = false);
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => PaymentFailureScreen(
            errorCode: 'NET_ERR',
            errorMessage: 'Payment initiation error: $e',
            plan: widget.selectedPlan,
            isYearly: widget.isYearly,
          ),
        ),
      );
    }
  }

  Future<void> _verifyAndFinalize({
    required String orderId,
    required String paymentId,
    required String signature,
  }) async {
    try {
      // 3. Server-Side HMAC-SHA256 Signature Verification via Backend
      final verifyRes = await _subscriptionService.verifyPayment(
        orderId: orderId,
        paymentId: paymentId,
        signature: signature,
        planCode: widget.selectedPlan.planCode,
        planName: widget.selectedPlan.name,
        amountInr: totalAmount,
        billingInterval: widget.isYearly ? 'yearly' : 'monthly',
      );

      if (!mounted) return;
      setState(() => _isProcessing = false);

      if (verifyRes['is_verified'] == true && verifyRes['status'] == 'captured') {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (_) => PaymentSuccessScreen(
              planName: widget.selectedPlan.name,
              amountPaid: totalAmount,
              orderId: orderId,
              paymentId: paymentId,
              verificationNote: verifyRes['message']?.toString(),
            ),
          ),
        );
      } else {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (_) => PaymentFailureScreen(
              errorCode: 'UNVERIFIED',
              errorMessage: verifyRes['message']?.toString() ??
                  'Payment could not be verified by the server.',
              plan: widget.selectedPlan,
              isYearly: widget.isYearly,
            ),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isProcessing = false);
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => PaymentFailureScreen(
            errorCode: 'VERIFY_FAIL',
            errorMessage: 'Server signature verification failed: $e',
            plan: widget.selectedPlan,
            isYearly: widget.isYearly,
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Order Checkout', style: AppTextStyles.titleLarge),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, color: AppColors.navy),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: Stack(
        children: [
          SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 120),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 1. Order Summary Card
                _buildOrderSummaryCard(),

                const SizedBox(height: 18),

                // 2. Beneficiary / Senior Details
                _buildSeniorProfileCard(),

                const SizedBox(height: 18),

                // 3. Payment Methods
                _buildPaymentMethodSection(),

                const SizedBox(height: 18),

                // 4. Security & Compliance Badge
                _buildSecurityBadge(),

                const SizedBox(height: 24),

                // 5. Pay Now Button
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primaryBlue,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                      elevation: 3,
                    ),
                    onPressed: _isProcessing ? null : _initiateRazorpayPayment,
                    child: Text(
                      'Pay ₹${totalAmount.toInt()} Securely with Razorpay',
                      style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w900),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Processing Loading Overlay
          if (_isProcessing)
            Container(
              color: Colors.black.withAlpha(120),
              child: Center(
                child: Container(
                  padding: const EdgeInsets.all(24),
                  margin: const EdgeInsets.symmetric(horizontal: 32),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: const Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircularProgressIndicator(color: AppColors.primaryBlue, strokeWidth: 3.5),
                      SizedBox(height: 18),
                      Text(
                        'Processing Secure Payment...',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: AppColors.navy,
                        ),
                      ),
                      SizedBox(height: 6),
                      Text(
                        'Connecting to Razorpay gateway & verifying encrypted server tokens. Please do not close this window.',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 13, color: AppColors.textSecondary, height: 1.4),
                      ),
                    ],
                  ),
                ),
              ),
            ),

          // Floating SOS button
          Positioned(
            right: 18,
            bottom: 24,
            child: const CircularSOSButton(),
          ),
        ],
      ),
    );
  }

  Widget _buildOrderSummaryCard() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: AppColors.cardBorder),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withAlpha(6),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'ORDER SUMMARY',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w900,
                  color: AppColors.textLight,
                  letterSpacing: 1,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.primaryLight,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  widget.isYearly ? 'ANNUAL BILLING' : 'MONTHLY BILLING',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: AppColors.primaryBlue,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          Text(
            widget.selectedPlan.name,
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w900,
              color: AppColors.navy,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            widget.selectedPlan.tagline,
            style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
          ),

          const SizedBox(height: 16),
          const Divider(height: 1, color: AppColors.divider),
          const SizedBox(height: 14),

          _buildPriceRow('Base Plan Membership', '₹${basePrice.toInt()}'),
          const SizedBox(height: 8),
          _buildPriceRow('Healthcare GST (18%)', '₹${gstTaxAmount.toInt()}'),
          const SizedBox(height: 8),
          _buildPriceRow('Emergency Concierge Setup', 'FREE', valueColor: AppColors.mintGreen),

          const SizedBox(height: 14),
          const Divider(height: 1, color: AppColors.divider),
          const SizedBox(height: 14),

          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Total Payable Amount',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w900,
                  color: AppColors.navy,
                ),
              ),
              Text(
                '₹${totalAmount.toInt()}',
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w900,
                  color: AppColors.primaryBlue,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPriceRow(String label, String value, {Color? valueColor}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 14, color: AppColors.textSecondary, fontWeight: FontWeight.w500),
        ),
        Text(
          value,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: valueColor ?? AppColors.navy,
          ),
        ),
      ],
    );
  }

  Widget _buildSeniorProfileCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: const Row(
        children: [
          CircleAvatar(
            radius: 22,
            backgroundColor: AppColors.primaryLight,
            child: Icon(Icons.person_rounded, color: AppColors.primaryBlue, size: 24),
          ),
          SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Beneficiary: Ramesh Sharma (Dadaji)',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: AppColors.navy,
                  ),
                ),
                SizedBox(height: 2),
                Text(
                  'Care Account: ES-74921 • +91 98765 43210',
                  style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
                ),
              ],
            ),
          ),
          Icon(Icons.check_circle_rounded, color: AppColors.mintGreen, size: 20),
        ],
      ),
    );
  }

  Widget _buildPaymentMethodSection() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Payment Gateway',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w900,
              color: AppColors.navy,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Powered by official Razorpay Payment Suite (PCI-DSS Level 1 Compliant)',
            style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
          ),
          const SizedBox(height: 14),

          _buildPaymentMethodOption(
            title: 'Razorpay All-in-One Gateway',
            subtitle: 'UPI (GPay/PhonePe), Credit & Debit Cards, Net Banking, EMI',
            icon: Icons.account_balance_wallet_rounded,
            value: 'razorpay_upi',
          ),
        ],
      ),
    );
  }

  Widget _buildPaymentMethodOption({
    required String title,
    required String subtitle,
    required IconData icon,
    required String value,
  }) {
    final isSelected = _selectedPaymentMethod == value;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isSelected ? AppColors.primaryLight : Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isSelected ? AppColors.primaryBlue : AppColors.cardBorder,
        ),
      ),
      child: Row(
        children: [
          CircleAvatar(
            backgroundColor: isSelected ? AppColors.primaryBlue : AppColors.background,
            child: Icon(icon, color: isSelected ? Colors.white : AppColors.textSecondary, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: AppColors.navy),
                ),
                Text(
                  subtitle,
                  style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                ),
              ],
            ),
          ),
          Radio<String>(
            value: value,
            groupValue: _selectedPaymentMethod,
            activeColor: AppColors.primaryBlue,
            onChanged: (val) {
              if (val != null) setState(() => _selectedPaymentMethod = val);
            },
          ),
        ],
      ),
    );
  }

  Widget _buildSecurityBadge() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFF0FDF4),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFDCFCE7)),
      ),
      child: const Row(
        children: [
          Icon(Icons.lock_rounded, color: AppColors.mintGreen, size: 20),
          SizedBox(width: 10),
          Expanded(
            child: Text(
              '256-Bit SSL Encrypted Transaction. Card/UPI details are never stored on Elderly Seva servers.',
              style: TextStyle(
                fontSize: 12,
                color: Color(0xFF166534),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
