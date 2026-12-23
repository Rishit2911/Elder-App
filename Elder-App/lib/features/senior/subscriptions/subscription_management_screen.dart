import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/widgets/circular_sos_button.dart';
import '../../../data/models/subscription_model.dart';
import '../../../data/services/subscription_service.dart';
import 'subscription_plans_screen.dart';

class SubscriptionManagementScreen extends StatefulWidget {
  const SubscriptionManagementScreen({super.key});

  @override
  State<SubscriptionManagementScreen> createState() => _SubscriptionManagementScreenState();
}

class _SubscriptionManagementScreenState extends State<SubscriptionManagementScreen> {
  final SubscriptionService _subscriptionService = SubscriptionService();

  UserSubscriptionModel? _subscription;
  List<PaymentTransactionModel> _transactions = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    setState(() => _isLoading = true);
    try {
      final sub = await _subscriptionService.getCurrentSubscription();
      final txs = await _subscriptionService.getTransactionHistory();

      if (mounted) {
        setState(() {
          _subscription = sub;
          _transactions = txs;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString().replaceFirst('Exception: ', '')),
            backgroundColor: AppColors.coralRed,
          ),
        );
      }
    }
  }

  void _confirmCancelSubscription() {
    if (_subscription == null) return;

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: const Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: AppColors.warmAmber, size: 28),
            SizedBox(width: 8),
            Text('Cancel Membership?', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Are you sure you want to cancel your ${_subscription!.planName}?',
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, height: 1.4),
            ),
            const SizedBox(height: 8),
            const Text(
              'You will retain your plan benefits until the end of your current billing cycle. '
              'Automatic renewals will be disabled immediately.',
              style: TextStyle(fontSize: 13.5, color: AppColors.textSecondary, height: 1.4),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Keep Membership', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.coralRed,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            onPressed: () async {
              Navigator.pop(ctx);
              setState(() => _isLoading = true);
              try {
                await _subscriptionService.cancelSubscription(subscriptionId: _subscription!.id);
                await _loadData();
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Membership auto-renewal has been cancelled.'),
                      backgroundColor: AppColors.navy,
                    ),
                  );
                }
              } catch (e) {
                if (mounted) {
                  setState(() => _isLoading = false);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(e.toString().replaceFirst('Exception: ', '')),
                      backgroundColor: AppColors.coralRed,
                    ),
                  );
                }
              }
            },
            child: const Text('Confirm Cancel', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Subscription Management', style: AppTextStyles.titleLarge),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, color: AppColors.navy),
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded, color: AppColors.primaryBlue),
            onPressed: _loadData,
          ),
        ],
      ),
      body: Stack(
        children: [
          _isLoading
              ? const Center(child: CircularProgressIndicator(color: AppColors.primaryBlue))
              : SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(18, 14, 18, 120),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Current Plan Card
                      if (_subscription != null) _buildActivePlanCard(_subscription!),

                      const SizedBox(height: 22),

                      // Upgrade / Change Plan Action Card
                      _buildChangePlanBanner(),

                      const SizedBox(height: 24),

                      // Included Features in Plan
                      if (_subscription != null) _buildBenefitsSection(_subscription!),

                      const SizedBox(height: 24),

                      // Transaction History Ledger
                      _buildTransactionHistorySection(),

                      const SizedBox(height: 24),

                      // Danger zone: Cancel Membership
                      if (_subscription != null && _subscription!.isActive)
                        _buildCancelSection(),
                    ],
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

  Widget _buildActivePlanCard(UserSubscriptionModel sub) {
    final startStr = DateFormat('dd MMM yyyy').format(sub.startDate);
    final endStr = DateFormat('dd MMM yyyy').format(sub.endDate);

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: sub.isActive ? AppColors.mintGreen : AppColors.cardBorder,
          width: 2,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withAlpha(8),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: sub.isActive ? AppColors.mintBg : AppColors.coralLight,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    Icon(
                      sub.isActive ? Icons.check_circle_rounded : Icons.pause_circle_rounded,
                      size: 14,
                      color: sub.isActive ? AppColors.mintGreen : AppColors.coralRed,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      sub.status.toUpperCase(),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                        color: sub.isActive ? AppColors.mintGreen : AppColors.coralRed,
                      ),
                    ),
                  ],
                ),
              ),
              Text(
                '₹${sub.priceInr.toInt()}/period',
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w900,
                  color: AppColors.primaryBlue,
                ),
              ),
            ],
          ),

          const SizedBox(height: 14),

          Text(
            sub.planName,
            style: const TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w900,
              color: AppColors.navy,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            sub.isActive
                ? 'Active care coverage with ${sub.daysRemaining} days remaining in cycle'
                : 'Membership is currently ${sub.status}. Tap upgrade to reactivate.',
            style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
          ),

          const SizedBox(height: 16),
          const Divider(height: 1, color: AppColors.divider),
          const SizedBox(height: 14),

          _buildDetailRow('Activated Date', startStr),
          const SizedBox(height: 6),
          _buildDetailRow('Renewal / Expiry Date', endStr),
          if (sub.displayProviderName != null) ...[
            const SizedBox(height: 6),
            _buildDetailRow('Payment Gateway', sub.displayProviderName!),
          ],
          if (sub.mandateStatus != null && sub.mandateStatus!.isNotEmpty) ...[
            const SizedBox(height: 6),
            _buildDetailRow('Mandate Status', sub.mandateStatus!.toUpperCase()),
          ],
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Auto-Renew',
                style: TextStyle(fontSize: 13.5, color: AppColors.textSecondary, fontWeight: FontWeight.w500),
              ),
              Row(
                children: [
                  Text(
                    sub.autoRenew ? 'Enabled' : 'Disabled',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: sub.autoRenew ? AppColors.mintGreen : AppColors.coralRed,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Switch.adaptive(
                    value: sub.autoRenew,
                    onChanged: sub.isActive
                        ? (newVal) async {
                            try {
                              await _subscriptionService.updateAutoRenew(
                                subscriptionId: sub.id,
                                autoRenew: newVal,
                              );
                              await _loadData();
                            } catch (e) {
                              if (!mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(e.toString().replaceFirst('Exception: ', '')),
                                  backgroundColor: AppColors.coralRed,
                                ),
                              );
                            }
                          }
                        : null,
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDetailRow(String label, String value, {Color? valueColor}) {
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
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
            color: valueColor ?? AppColors.navy,
          ),
        ),
      ],
    );
  }

  Widget _buildChangePlanBanner() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.primaryLight,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.primaryBlue.withAlpha(50)),
      ),
      child: Row(
        children: [
          const CircleAvatar(
            radius: 22,
            backgroundColor: AppColors.primaryBlue,
            child: Icon(Icons.workspace_premium_rounded, color: Colors.white, size: 24),
          ),
          const SizedBox(width: 14),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Switch or Upgrade Plan',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: AppColors.navy,
                  ),
                ),
                SizedBox(height: 2),
                Text(
                  'Explore Platinum Concierge or compare benefits across tiers.',
                  style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
                ),
              ],
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primaryBlue,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const SubscriptionPlansScreen()),
              ).then((_) => _loadData());
            },
            child: const Text('View All', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
          ),
        ],
      ),
    );
  }

  Widget _buildBenefitsSection(UserSubscriptionModel sub) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Active Plan Inclusions',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w900,
              color: AppColors.navy,
            ),
          ),
          const SizedBox(height: 12),

          ...sub.features.map(
            (f) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  const Icon(Icons.check_circle_rounded, color: AppColors.mintGreen, size: 18),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      f,
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTransactionHistorySection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Payment & Billing History',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w900,
            color: AppColors.navy,
          ),
        ),
        const SizedBox(height: 4),
        const Text(
          'Official receipts across Razorpay & Paytm',
          style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
        ),
        const SizedBox(height: 12),

        if (_transactions.isEmpty)
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: AppColors.cardBorder),
            ),
            child: const Center(
              child: Text('No transaction history found', style: TextStyle(color: AppColors.textSecondary)),
            ),
          )
        else
          ..._transactions.map((tx) => _buildTransactionCard(tx)),
      ],
    );
  }

  Widget _buildTransactionCard(PaymentTransactionModel tx) {
    final dateStr = DateFormat('dd MMM yyyy, hh:mm a').format(tx.createdAt);

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                tx.purpose,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: AppColors.navy,
                ),
              ),
              Text(
                '₹${tx.amountInr.toInt()}',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w900,
                  color: AppColors.navy,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                dateStr,
                style: const TextStyle(fontSize: 12, color: AppColors.textLight, fontWeight: FontWeight.w500),
              ),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    margin: const EdgeInsets.only(right: 6),
                    decoration: BoxDecoration(
                      color: AppColors.primaryLight,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      tx.displayProvider.toUpperCase(),
                      style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        color: AppColors.primaryBlue,
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: tx.isSuccessful
                          ? AppColors.mintBg
                          : (tx.status == 'pending_verification' ? const Color(0xFFFEF3C7) : AppColors.coralLight),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      tx.status.toUpperCase(),
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        color: tx.isSuccessful
                            ? AppColors.mintGreen
                            : (tx.status == 'pending_verification' ? AppColors.warmAmber : AppColors.coralRed),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'ID: ${tx.orderId}',
                style: const TextStyle(fontSize: 11, color: AppColors.textLight),
              ),
              TextButton.icon(
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: () {
                  showDialog(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                      title: const Text('Payment Receipt'),
                      content: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Gateway: ${tx.displayProvider}'),
                          if (tx.paymentMethod != null) Text('Method: ${tx.paymentMethod}'),
                          Text('Order ID: ${tx.orderId}'),
                          if (tx.paymentId != null) Text('Payment ID: ${tx.paymentId}'),
                          Text('Amount: INR ${tx.amountInr.toStringAsFixed(2)}'),
                          Text('Status: ${tx.status.toUpperCase()}'),
                          if (tx.failureReason != null && tx.failureReason!.isNotEmpty)
                            Text('Note: ${tx.failureReason}'),
                          Text('Date: ${DateFormat('dd MMM yyyy').format(tx.createdAt)}'),
                        ],
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(ctx),
                          child: const Text('Close'),
                        ),
                      ],
                    ),
                  );
                },
                icon: const Icon(Icons.receipt_long_rounded, size: 14, color: AppColors.primaryBlue),
                label: const Text('Receipt', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.primaryBlue)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCancelSection() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.coralLight,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.coralRed.withAlpha(70)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Cancel Membership',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: AppColors.coralRed,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Cancelling will turn off automatic renewal. Your senior healthcare benefits will stay active until the end of the current paid billing period.',
            style: TextStyle(fontSize: 12.5, color: AppColors.navy, height: 1.3),
          ),
          const SizedBox(height: 12),
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.coralRed,
              side: const BorderSide(color: AppColors.coralRed),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            onPressed: _confirmCancelSubscription,
            child: const Text('Cancel Auto-Renewal', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }
}
