import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/voice_navigation_helper.dart';
import '../../../core/widgets/circular_sos_button.dart';
import '../../../data/models/subscription_model.dart';
import '../../../data/services/subscription_service.dart';
import 'payment_checkout_screen.dart';
import 'subscription_management_screen.dart';

class SubscriptionPlansScreen extends StatefulWidget {
  const SubscriptionPlansScreen({super.key});

  @override
  State<SubscriptionPlansScreen> createState() => _SubscriptionPlansScreenState();
}

class _SubscriptionPlansScreenState extends State<SubscriptionPlansScreen> {
  final SubscriptionService _subscriptionService = SubscriptionService();

  bool _isYearly = true;
  String _selectedPlanCode = 'family_monthly';
  List<SubscriptionPlanModel> _plans = [];
  UserSubscriptionModel? _currentSubscription;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadPlans();
  }

  Future<void> _loadPlans() async {
    setState(() => _isLoading = true);
    try {
      final plans = await _subscriptionService.getPlans();
      final currentSub = await _subscriptionService.getCurrentSubscription().catchError(
            (_) => UserSubscriptionModel.empty(),
          );

      if (mounted) {
        setState(() {
          _plans = plans;
          _currentSubscription = currentSub;
          _selectedPlanCode = currentSub.isActive
              ? currentSub.planCode
              : (plans.isNotEmpty ? plans.first.planCode : '');
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _plans = [];
          _currentSubscription = UserSubscriptionModel.empty();
          _isLoading = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Unable to load subscription plans: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Elderly Seva Care Membership', style: AppTextStyles.titleLarge),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, color: AppColors.navy),
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          TextButton.icon(
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const SubscriptionManagementScreen()),
              );
            },
            icon: const Icon(Icons.badge_rounded, color: AppColors.primaryBlue, size: 18),
            label: const Text(
              'My Plan',
              style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.primaryBlue),
            ),
          ),
        ],
      ),
      body: Stack(
        children: [
          _isLoading
              ? const Center(child: CircularProgressIndicator(color: AppColors.primaryBlue))
              : SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(18, 12, 18, 110),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Active plan banner if already subscribed
                      if (_currentSubscription != null && _currentSubscription!.isActive)
                        _buildCurrentMembershipBanner(_currentSubscription!),

                      const SizedBox(height: 14),

                      // Header Hero
                      const Text(
                        'Choose Your Peace of Mind',
                        style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w900,
                          color: AppColors.navy,
                          letterSpacing: -0.3,
                        ),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Complete geriatric doctor coverage, 24x7 emergency response, and verified nursing for loved ones.',
                        style: TextStyle(fontSize: 14, color: AppColors.textSecondary, height: 1.4),
                      ),

                      const SizedBox(height: 20),

                      // Billing Interval Toggle: Monthly vs Yearly (Save 17%)
                      _buildIntervalToggle(),

                      const SizedBox(height: 20),

                      // Plan Cards
                      ..._plans.map((plan) => _buildPlanCard(plan)),

                      const SizedBox(height: 16),

                      // Senior Care Guarantee Card
                      _buildTrustGuaranteeCard(),
                    ],
                  ),
                ),

          const Positioned(
            left: 18,
            bottom: 24,
            child: VoiceCommandButton(),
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

  Widget _buildCurrentMembershipBanner(UserSubscriptionModel sub) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.mintBg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.mintGreen, width: 1.5),
      ),
      child: Row(
        children: [
          const CircleAvatar(
            radius: 22,
            backgroundColor: AppColors.mintGreen,
            child: Icon(Icons.verified_rounded, color: Colors.white, size: 24),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      sub.planName,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                        color: Color(0xFF1E6C47),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Text(
                        'ACTIVE',
                        style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: AppColors.mintGreen),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  'Valid until ${sub.endDate.day}/${sub.endDate.month}/${sub.endDate.year} (${sub.daysRemaining} days left)',
                  style: const TextStyle(fontSize: 12.5, color: Color(0xFF2E7D32), fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              side: const BorderSide(color: AppColors.mintGreen),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const SubscriptionManagementScreen()),
              );
            },
            child: const Text('Manage', style: TextStyle(color: Color(0xFF1E6C47), fontWeight: FontWeight.w800, fontSize: 12)),
          ),
        ],
      ),
    );
  }

  Widget _buildIntervalToggle() {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppColors.primaryLight,
        borderRadius: BorderRadius.circular(28),
      ),
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              onTap: () => setState(() => _isYearly = false),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 12),
                decoration: BoxDecoration(
                  color: !_isYearly ? AppColors.primaryBlue : Colors.transparent,
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Center(
                  child: Text(
                    'Monthly Billing',
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w800,
                      color: !_isYearly ? Colors.white : AppColors.textSecondary,
                    ),
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: GestureDetector(
              onTap: () => setState(() => _isYearly = true),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 12),
                decoration: BoxDecoration(
                  color: _isYearly ? AppColors.primaryBlue : Colors.transparent,
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      'Annual Plan',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        color: _isYearly ? Colors.white : AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: _isYearly ? AppColors.warmAmber : const Color(0xFFD97706),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Text(
                        'SAVE 17%',
                        style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, color: Colors.white),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPlanCard(SubscriptionPlanModel plan) {
    final isSelected = _selectedPlanCode == plan.planCode;
    final isCurrentActive = _currentSubscription?.planCode == plan.planCode && _currentSubscription?.isActive == true;
    final price = _isYearly ? plan.yearlyPriceInr : plan.monthlyPriceInr;
    final billingLabel = _isYearly ? '/year' : '/month';

    return Container(
      margin: const EdgeInsets.only(bottom: 20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: isSelected ? AppColors.primaryBlue : AppColors.cardBorder,
          width: isSelected ? 2.5 : 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: isSelected ? AppColors.primaryBlue.withAlpha(25) : Colors.black.withAlpha(6),
            blurRadius: isSelected ? 14 : 8,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Popular / Badge ribbon
          if (plan.badge != null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 6),
              decoration: BoxDecoration(
                color: plan.isPopular ? AppColors.primaryBlue : const Color(0xFF4A5D78),
                borderRadius: const BorderRadius.vertical(top: Radius.circular(21)),
              ),
              child: Text(
                plan.badge!.toUpperCase(),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w900,
                  color: Colors.white,
                  letterSpacing: 1,
                ),
              ),
            ),

          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            plan.name,
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w900,
                              color: AppColors.navy,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            plan.tagline,
                            style: const TextStyle(fontSize: 13, color: AppColors.textSecondary, height: 1.3),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Radio<String>(
                      value: plan.planCode,
                      groupValue: _selectedPlanCode,
                      activeColor: AppColors.primaryBlue,
                      onChanged: (val) {
                        if (val != null) setState(() => _selectedPlanCode = val);
                      },
                    ),
                  ],
                ),

                const SizedBox(height: 16),

                // Price display
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    const Text(
                      '₹',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w900,
                        color: AppColors.navy,
                      ),
                    ),
                    Text(
                      price.toInt().toString(),
                      style: const TextStyle(
                        fontSize: 34,
                        fontWeight: FontWeight.w900,
                        color: AppColors.navy,
                        letterSpacing: -1,
                      ),
                    ),
                    Text(
                      ' $billingLabel',
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    if (_isYearly) ...[
                      const Spacer(),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: AppColors.mintBg,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '₹${(plan.monthlyPriceInr * 10 / 12).toInt()}/mo equivalent',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF1E6C47),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),

                const SizedBox(height: 16),
                const Divider(height: 1, color: AppColors.divider),
                const SizedBox(height: 16),

                // Features Checklist
                const Text(
                  'Membership Benefits Included:',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: AppColors.navy,
                  ),
                ),
                const SizedBox(height: 10),

                ...plan.features.map(
                  (f) => Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.check_circle_rounded, color: AppColors.mintGreen, size: 18),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            f,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                const SizedBox(height: 18),

                // Select / Checkout Button
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: isCurrentActive
                          ? AppColors.mintGreen
                          : (isSelected ? AppColors.primaryBlue : AppColors.primaryLight),
                      foregroundColor: isSelected || isCurrentActive ? Colors.white : AppColors.primaryBlue,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                      elevation: isSelected ? 2 : 0,
                    ),
                    onPressed: () {
                      setState(() => _selectedPlanCode = plan.planCode);
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => PaymentCheckoutScreen(
                            selectedPlan: plan,
                            isYearly: _isYearly,
                          ),
                        ),
                      ).then((_) => _loadPlans());
                    },
                    child: Text(
                      isCurrentActive
                          ? 'Current Active Plan • Renew / Extend'
                          : (isSelected ? 'Select Plan & Proceed to Checkout' : 'Choose This Plan'),
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTrustGuaranteeCard() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.backgroundWarm,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFF3E5C7)),
      ),
      child: const Row(
        children: [
          CircleAvatar(
            radius: 24,
            backgroundColor: Color(0xFFFFF3CD),
            child: Icon(Icons.shield_rounded, color: Color(0xFFB45309), size: 28),
          ),
          SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '100% Senior Care Guarantee',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF78350F),
                  ),
                ),
                SizedBox(height: 2),
                Text(
                  'Cancel anytime with prorated refund. Zero hidden charges. 24x7 phone concierge for seniors.',
                  style: TextStyle(fontSize: 12.5, color: Color(0xFF92400E), height: 1.3),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
