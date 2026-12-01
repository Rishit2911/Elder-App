/// Represents a subscription membership tier
class SubscriptionPlanModel {
  final String id;
  final String planCode;
  final String name;
  final String tagline;
  final String description;
  final double monthlyPriceInr;
  final double yearlyPriceInr;
  final List<String> features;
  final bool isPopular;
  final String? badge;

  const SubscriptionPlanModel({
    required this.id,
    required this.planCode,
    required this.name,
    required this.tagline,
    required this.description,
    required this.monthlyPriceInr,
    required this.yearlyPriceInr,
    required this.features,
    this.isPopular = false,
    this.badge,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'plan_code': planCode,
      'name': name,
      'tagline': tagline,
      'description': description,
      'monthly_price_inr': monthlyPriceInr,
      'yearly_price_inr': yearlyPriceInr,
      'features': features,
      'is_popular': isPopular,
      'badge': badge,
    };
  }

  factory SubscriptionPlanModel.fromMap(Map<String, dynamic> map) {
    return SubscriptionPlanModel(
      id: map['id']?.toString() ?? '',
      planCode: map['plan_code']?.toString() ?? '',
      name: map['name']?.toString() ?? '',
      tagline: map['tagline']?.toString() ?? '',
      description: map['description']?.toString() ?? '',
      monthlyPriceInr: (map['monthly_price_inr'] as num?)?.toDouble() ??
          (map['price_inr'] as num?)?.toDouble() ??
          499.0,
      yearlyPriceInr: (map['yearly_price_inr'] as num?)?.toDouble() ??
          ((map['monthly_price_inr'] as num?)?.toDouble() ?? 499.0) * 10, // 2 months free
      features: (map['features'] as List<dynamic>?)?.map((e) => e.toString()).toList() ??
          (map['features_json'] is List
              ? (map['features_json'] as List).map((e) => e.toString()).toList()
              : const []),
      isPopular: map['is_popular'] == true,
      badge: map['badge']?.toString(),
    );
  }

  /// Default standard care plans aligned with database schema (database/schema.sql)
  static List<SubscriptionPlanModel> get defaultPlans => const [
        SubscriptionPlanModel(
          id: 'plan-basic',
          planCode: 'basic_monthly',
          name: 'Silver Care Plan',
          tagline: 'Essential senior health monitoring & emergency coverage',
          description: 'Perfect for independent seniors needing health tracking and emergency protection.',
          monthlyPriceInr: 499.0,
          yearlyPriceInr: 4990.0,
          features: [
            '24x7 Emergency SOS 1-Tap Alerts',
            'Full RAM AI Voice Assistant Access',
            'Medication Reminders & Adherence Tracking',
            'Up to 2 Linked Family Members',
            'Vital Signs Logging & History',
          ],
          isPopular: false,
          badge: 'Essential',
        ),
        SubscriptionPlanModel(
          id: 'plan-family',
          planCode: 'family_monthly',
          name: 'Gold Care Plan',
          tagline: 'Comprehensive family concierge & verified doctor care',
          description: 'Most popular plan for seniors and families seeking peace of mind.',
          monthlyPriceInr: 999.0,
          yearlyPriceInr: 9990.0,
          features: [
            'All Silver Care Features Included',
            '1 Free Monthly Doctor Teleconsultation',
            'Unlimited Linked Family Members',
            'Priority Emergency Ambulance Dispatch',
            'Dedicated Health Concierge Support',
            'Weekly Senior Health Reports via WhatsApp',
          ],
          isPopular: true,
          badge: 'Most Popular',
        ),
        SubscriptionPlanModel(
          id: 'plan-premium',
          planCode: 'premium_monthly',
          name: 'Platinum Concierge',
          tagline: 'Full-service geriatric care with dedicated nurse visits',
          description: 'End-to-end luxury care management for chronic care and elderly assistance.',
          monthlyPriceInr: 1999.0,
          yearlyPriceInr: 19990.0,
          features: [
            'All Gold Care Features Included',
            'Monthly In-Person Nurse Vital Checkup',
            'Unlimited Doctor Teleconsultations',
            'Guaranteed 15-Minute Emergency Response',
            'Automated Fall Detection Integration',
            'Direct Access to Senior Care Manager',
          ],
          isPopular: false,
          badge: 'VIP Care',
        ),
      ];
}

/// Represents the active subscription status of the current user
class UserSubscriptionModel {
  final String id;
  final String userId;
  final String planCode;
  final String planName;
  final double priceInr;
  final String status; // 'active', 'trial', 'expired', 'cancelled'
  final DateTime startDate;
  final DateTime endDate;
  final bool autoRenew;
  final List<String> features;

  const UserSubscriptionModel({
    required this.id,
    required this.userId,
    required this.planCode,
    required this.planName,
    required this.priceInr,
    required this.status,
    required this.startDate,
    required this.endDate,
    this.autoRenew = true,
    this.features = const [],
  });

  bool get isActive =>
      status.toLowerCase() == 'active' &&
      !endDate.isBefore(DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day));
  bool get isTrial => status.toLowerCase() == 'trial';
  bool get isExpired =>
      status.toLowerCase() == 'expired' ||
      (status.toLowerCase() == 'active' &&
          endDate.isBefore(DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day)));

  int get daysRemaining {
    final now = DateTime.now();
    final diff = endDate.difference(now).inDays;
    return diff > 0 ? diff : 0;
  }

  factory UserSubscriptionModel.empty() => UserSubscriptionModel(
        id: '',
        userId: '',
        planCode: '',
        planName: 'No Active Plan',
        priceInr: 0.0,
        status: 'none',
        startDate: DateTime.now(),
        endDate: DateTime.now(),
        autoRenew: false,
        features: const [],
      );

  factory UserSubscriptionModel.fromMap(Map<String, dynamic> map) {
    final rawStatus = map['status']?.toString() ?? 'none';
    return UserSubscriptionModel(
      id: map['id']?.toString() ?? '',
      userId: map['user_id']?.toString() ?? '',
      planCode: map['plan_code']?.toString() ?? '',
      planName: map['plan_name']?.toString() ?? (rawStatus == 'none' ? 'No Active Plan' : 'Care Plan'),
      priceInr: (map['price_inr'] as num?)?.toDouble() ?? 0.0,
      status: rawStatus,
      startDate: map['start_date'] != null
          ? (DateTime.tryParse(map['start_date'].toString()) ?? DateTime.now())
          : DateTime.now(),
      endDate: map['end_date'] != null
          ? (DateTime.tryParse(map['end_date'].toString()) ?? DateTime.now())
          : DateTime.now(),
      autoRenew: map['auto_renew'] == true,
      features: (map['features'] as List<dynamic>?)?.map((e) => e.toString()).toList() ?? const [],
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'user_id': userId,
      'plan_code': planCode,
      'plan_name': planName,
      'price_inr': priceInr,
      'status': status,
      'start_date': startDate.toIso8601String(),
      'end_date': endDate.toIso8601String(),
      'auto_renew': autoRenew,
      'features': features,
    };
  }

  static UserSubscriptionModel get sampleActiveSubscription => UserSubscriptionModel(
        id: 'sub-active-8831',
        userId: 'usr-dadaji-001',
        planCode: 'family_monthly',
        planName: 'Gold Care Membership',
        priceInr: 999.0,
        status: 'active',
        startDate: DateTime.now().subtract(const Duration(days: 20)),
        endDate: DateTime.now().add(const Duration(days: 345)),
        autoRenew: true,
        features: const [
          '24x7 Emergency SOS 1-Tap Alerts',
          'Full RAM AI Voice Assistant Access',
          '1 Free Monthly Doctor Teleconsultation',
          'Unlimited Linked Family Members',
          'Dedicated Health Concierge Support',
        ],
      );
}

/// Represents a financial transaction ledger item
class PaymentTransactionModel {
  final String id;
  final String orderId;
  final String? paymentId;
  final double amountInr;
  final String currency;
  final String purpose;
  final String gatewayProvider;
  final String status; // 'created', 'captured', 'failed', 'refunded'
  final String? receiptUrl;
  final DateTime createdAt;

  const PaymentTransactionModel({
    required this.id,
    required this.orderId,
    this.paymentId,
    required this.amountInr,
    this.currency = 'INR',
    required this.purpose,
    this.gatewayProvider = 'razorpay',
    required this.status,
    this.receiptUrl,
    required this.createdAt,
  });

  bool get isSuccessful => status.toLowerCase() == 'captured' || status.toLowerCase() == 'success';

  factory PaymentTransactionModel.fromMap(Map<String, dynamic> map) {
    return PaymentTransactionModel(
      id: map['id']?.toString() ?? '',
      orderId: map['gateway_order_id']?.toString() ?? map['order_id']?.toString() ?? '',
      paymentId: map['gateway_payment_id']?.toString() ?? map['payment_id']?.toString(),
      amountInr: (map['amount_inr'] as num?)?.toDouble() ?? 0.0,
      currency: map['currency']?.toString() ?? 'INR',
      purpose: map['purpose']?.toString() ?? 'subscription',
      gatewayProvider: map['gateway_provider']?.toString() ?? 'razorpay',
      status: map['status']?.toString() ?? 'captured',
      receiptUrl: map['receipt_url']?.toString(),
      createdAt: map['created_at'] != null
          ? (DateTime.tryParse(map['created_at'].toString()) ?? DateTime.now())
          : DateTime.now(),
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'gateway_order_id': orderId,
      'gateway_payment_id': paymentId,
      'amount_inr': amountInr,
      'currency': currency,
      'purpose': purpose,
      'gateway_provider': gatewayProvider,
      'status': status,
      'receipt_url': receiptUrl,
      'created_at': createdAt.toIso8601String(),
    };
  }

  static List<PaymentTransactionModel> get sampleTransactions => [
        PaymentTransactionModel(
          id: 'pay-tx-1001',
          orderId: 'order_RZP_9918231',
          paymentId: 'pay_RZP_8819234',
          amountInr: 999.0,
          currency: 'INR',
          purpose: 'Gold Care Membership (Annual Renewal)',
          gatewayProvider: 'razorpay',
          status: 'captured',
          receiptUrl: 'https://api.seniorcare.health/receipts/inv-2026-001.pdf',
          createdAt: DateTime.now().subtract(const Duration(days: 20)),
        ),
        PaymentTransactionModel(
          id: 'pay-tx-1002',
          orderId: 'order_RZP_7718231',
          paymentId: 'pay_RZP_6619234',
          amountInr: 450.0,
          currency: 'INR',
          purpose: 'Doctor Teleconsultation Consultation Fee',
          gatewayProvider: 'razorpay',
          status: 'captured',
          receiptUrl: 'https://api.seniorcare.health/receipts/inv-2026-002.pdf',
          createdAt: DateTime.now().subtract(const Duration(days: 45)),
        ),
      ];
}
