import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';
import '../../core/utils/voice_navigation_helper.dart';
import '../../data/models/user_model.dart';
import '../../data/services/api_service.dart';
import '../../data/services/auth_api_service.dart';
import '../auth/login_screen.dart';

class AdminDashboardScreen extends StatefulWidget {
  final ApiService? apiService;

  const AdminDashboardScreen({super.key, this.apiService});

  @override
  State<AdminDashboardScreen> createState() => _AdminDashboardScreenState();
}

class _AdminDashboardScreenState extends State<AdminDashboardScreen> {
  final AuthApiService _authApi = AuthApiService();
  late final ApiService _api;

  int _activeTabIndex = 0;
  bool _isLoading = true;
  String? _errorMessage;

  Map<String, dynamic> _overview = {};
  List<Map<String, dynamic>> _pendingCaregivers = [];
  List<Map<String, dynamic>> _allCaregivers = [];
  List<Map<String, dynamic>> _doctors = [];
  List<Map<String, dynamic>> _services = [];
  List<Map<String, dynamic>> _sosAlerts = [];
  List<Map<String, dynamic>> _bookings = [];
  List<Map<String, dynamic>> _disputes = [];
  List<Map<String, dynamic>> _payments = [];
  List<Map<String, dynamic>> _users = [];

  @override
  void initState() {
    super.initState();
    _api = widget.apiService ?? ApiService();
    _loadAdminData();
  }

  Future<void> _loadAdminData() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final overview = await _api.getAdminOverview();
      final pendingRes = await _api.getPendingCaregivers();
      final sosRes = await _api.getAdminSosAlerts();
      final bookingsRes = await _api.getAdminBookings();
      final disputesRes = await _api.getAdminDisputes();
      final paymentsRes = await _api.getAdminPayments();
      final usersRes = await _api.getAdminUsers();

      List<Map<String, dynamic>> allCg = [];
      try {
        final cgRes = await _api.getAllCaregiversAdmin();
        allCg = (cgRes['caregivers'] as List?)?.whereType<Map<String, dynamic>>().toList() ?? [];
      } catch (_) {}

      List<Map<String, dynamic>> docs = [];
      try {
        final dRes = await _api.getAllDoctorsAdmin();
        docs = (dRes['doctors'] as List?)?.whereType<Map<String, dynamic>>().toList() ?? [];
      } catch (_) {}

      List<Map<String, dynamic>> svcs = [];
      try {
        final sRes = await _api.getAdminServices();
        svcs = sRes.whereType<Map<String, dynamic>>().toList();
      } catch (_) {}

      if (!mounted) return;
      setState(() {
        _overview = overview;
        _pendingCaregivers = (pendingRes['pending_caregivers'] as List?)?.whereType<Map<String, dynamic>>().toList() ?? [];
        _allCaregivers = allCg;
        _doctors = docs;
        _services = svcs;
        _sosAlerts = (sosRes['alerts'] as List?)?.whereType<Map<String, dynamic>>().toList() ?? [];
        _bookings = (bookingsRes['bookings'] as List?)?.whereType<Map<String, dynamic>>().toList() ?? [];
        _disputes = disputesRes.whereType<Map<String, dynamic>>().toList();
        _payments = (paymentsRes['payments'] as List?)?.whereType<Map<String, dynamic>>().toList() ?? [];
        _users = (usersRes['users'] as List?)?.whereType<Map<String, dynamic>>().toList() ?? [];
        _isLoading = false;
      });
    } on SessionExpiredException {
      if (!mounted) return;
      await _authApi.clearSession();
      if (!mounted) return;
      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(builder: (_) => const LoginScreen(initialRole: UserRole.admin)),
        (route) => false,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = e.toString().replaceFirst('Exception: ', '');
        _isLoading = false;
      });
    }
  }

  Future<bool> _confirmSensitiveAction({
    required String title,
    required String message,
    String confirmLabel = 'Confirm',
    bool destructive = false,
  }) async {
    final res = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
        content: Text(message),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: destructive ? AppColors.coralRed : AppColors.primaryBlue,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
    return res == true;
  }

  Future<void> _approveCaregiver(String caregiverId) async {
    try {
      await _api.approveCaregiver(caregiverId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Caregiver approved.'), backgroundColor: AppColors.mintGreen),
      );
      await _loadAdminData();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: AppColors.coralRed),
      );
    }
  }

  Future<void> _rejectCaregiver(String caregiverId, String name) async {
    final ok = await _confirmSensitiveAction(
      title: 'Reject Caregiver Application?',
      message: 'Rejecting $name will mark their application rejected and disable bookings.',
      confirmLabel: 'Reject',
      destructive: true,
    );
    if (!ok) return;
    try {
      await _api.rejectCaregiver(caregiverId, reason: 'Verification documents incomplete');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Caregiver application rejected.'), backgroundColor: AppColors.navy),
      );
      await _loadAdminData();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: AppColors.coralRed),
      );
    }
  }

  Future<void> _suspendCaregiver(String caregiverId, String name) async {
    final ok = await _confirmSensitiveAction(
      title: 'Suspend Caregiver?',
      message: 'Suspending $name removes them from senior search and blocks new shift bookings.',
      confirmLabel: 'Suspend',
      destructive: true,
    );
    if (!ok) return;
    try {
      await _api.suspendCaregiver(caregiverId, reason: 'Suspended via Admin Console');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Caregiver suspended.'), backgroundColor: AppColors.warmAmber),
      );
      await _loadAdminData();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: AppColors.coralRed),
      );
    }
  }

  Future<void> _reinstateCaregiver(String caregiverId, String name) async {
    final ok = await _confirmSensitiveAction(
      title: 'Reinstate Caregiver?',
      message: 'Reinstating $name restores approved marketplace visibility and availability.',
      confirmLabel: 'Reinstate',
    );
    if (!ok) return;
    try {
      await _api.reinstateCaregiver(caregiverId, reason: 'Reinstated via Admin Console');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Caregiver reinstated.'), backgroundColor: AppColors.mintGreen),
      );
      await _loadAdminData();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: AppColors.coralRed),
      );
    }
  }

  Future<void> _verifyDoctor(String doctorId, String name, bool verify) async {
    final ok = await _confirmSensitiveAction(
      title: verify ? 'Verify Doctor Profile?' : 'Revoke Doctor Verification?',
      message: verify
          ? 'Mark $name as verified in the public doctor directory?'
          : 'Unverify $name and remove verified directory badge?',
      confirmLabel: verify ? 'Verify' : 'Unverify',
      destructive: !verify,
    );
    if (!ok) return;
    try {
      await _api.verifyDoctorAdmin(doctorId, isVerified: verify);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(verify ? 'Doctor verified.' : 'Doctor verification revoked.'),
          backgroundColor: AppColors.mintGreen,
        ),
      );
      await _loadAdminData();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: AppColors.coralRed),
      );
    }
  }

  Future<void> _toggleDoctorActive(String doctorId, String name, bool active) async {
    final ok = await _confirmSensitiveAction(
      title: active ? 'Activate Doctor?' : 'Deactivate Doctor?',
      message: active
          ? 'Restore $name to active clinic consultation listings?'
          : 'Deactivate $name so no new clinic appointments can be booked?',
      confirmLabel: active ? 'Activate' : 'Deactivate',
      destructive: !active,
    );
    if (!ok) return;
    try {
      await _api.toggleDoctorActiveAdmin(doctorId, isActive: active);
      if (!mounted) return;
      await _loadAdminData();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: AppColors.coralRed),
      );
    }
  }

  Future<void> _showCreateServiceDialog() async {
    final titleCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    final rateCtrl = TextEditingController(text: '350');
    String category = 'daily_companion';

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Text('Create Care Service', style: TextStyle(fontWeight: FontWeight.w800)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: titleCtrl, decoration: const InputDecoration(labelText: 'Service Title *')),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: category,
                  decoration: const InputDecoration(labelText: 'Category'),
                  items: const [
                    DropdownMenuItem(value: 'daily_companion', child: Text('Daily Companion')),
                    DropdownMenuItem(value: 'nursing_care', child: Text('Nursing Care')),
                    DropdownMenuItem(value: 'physiotherapy', child: Text('Physiotherapy')),
                    DropdownMenuItem(value: 'post_surgery', child: Text('Post-Surgery Care')),
                  ],
                  onChanged: (v) => setModalState(() => category = v ?? 'daily_companion'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: rateCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Base Hourly Rate (INR) *'),
                ),
                const SizedBox(height: 10),
                TextField(controller: descCtrl, maxLines: 2, decoration: const InputDecoration(labelText: 'Description *')),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                final title = titleCtrl.text.trim();
                final desc = descCtrl.text.trim();
                final rate = double.tryParse(rateCtrl.text.trim());
                if (title.isEmpty || desc.isEmpty || rate == null || rate <= 0) return;
                Navigator.pop(ctx);
                try {
                  await _api.createAdminService(
                    title: title,
                    category: category,
                    description: desc,
                    baseHourlyRate: rate,
                  );
                  await _loadAdminData();
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Marketplace service created.'), backgroundColor: AppColors.mintGreen),
                  );
                } catch (e) {
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: AppColors.coralRed),
                  );
                }
              },
              child: const Text('Create'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _toggleUserActive(String userId, String name, bool targetState) async {
    final ok = await _confirmSensitiveAction(
      title: targetState ? 'Activate User Account?' : 'Deactivate User Account?',
      message: targetState
          ? 'Re-enable sign-in access for $name?'
          : 'Deactivating $name will immediately block future logins.',
      confirmLabel: targetState ? 'Activate' : 'Deactivate',
      destructive: !targetState,
    );
    if (!ok) return;
    try {
      await _api.toggleUserActiveAdmin(userId, isActive: targetState);
      if (!mounted) return;
      await _loadAdminData();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: AppColors.coralRed),
      );
    }
  }

  Future<void> _resolveSosAlert(String sosId) async {
    final ok = await _confirmSensitiveAction(
      title: 'Resolve Emergency SOS Alert?',
      message: 'Mark this SOS incident as resolved in PostgreSQL?',
      confirmLabel: 'Resolve Incident',
    );
    if (!ok) return;
    try {
      await _api.resolveAdminSosAlert(sosId, notes: 'Resolved from Admin Console');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('SOS incident resolved in PostgreSQL.'), backgroundColor: AppColors.mintGreen),
      );
      await _loadAdminData();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: AppColors.coralRed),
      );
    }
  }

  Future<void> _resolveDispute(String disputeId) async {
    final ok = await _confirmSensitiveAction(
      title: 'Resolve Marketplace Dispute?',
      message: 'Close this dispute as reviewed and resolved?',
      confirmLabel: 'Resolve',
    );
    if (!ok) return;
    try {
      await _api.resolveAdminDispute(disputeId, resolutionNotes: 'Reviewed and resolved by admin');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Dispute resolved.'), backgroundColor: AppColors.mintGreen),
      );
      await _loadAdminData();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: AppColors.coralRed),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Row(
          children: [
            CircleAvatar(
              radius: 18,
              backgroundColor: AppColors.primaryBlue,
              child: Icon(Icons.admin_panel_settings_rounded, color: Colors.white, size: 20),
            ),
            SizedBox(width: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Elderly Seva Admin Portal',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.navy),
                ),
                Text(
                  'Live Operational Control & Safety Console',
                  style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
                ),
              ],
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded, color: AppColors.primaryBlue),
            tooltip: 'Refresh',
            onPressed: _loadAdminData,
          ),
          IconButton(
            icon: const Icon(Icons.logout_rounded, color: AppColors.coralRed),
            tooltip: 'Logout',
            onPressed: () async {
              await _authApi.logout();
              if (!context.mounted) return;
              Navigator.pushAndRemoveUntil(
                context,
                MaterialPageRoute(builder: (_) => const LoginScreen(initialRole: UserRole.admin)),
                (route) => false,
              );
            },
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Stack(
        children: [
          RefreshIndicator(
            onRefresh: _loadAdminData,
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 90),
              child: _isLoading
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: 60),
                        child: CircularProgressIndicator(color: AppColors.primaryBlue),
                      ),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (_errorMessage != null)
                          Container(
                            margin: const EdgeInsets.only(bottom: 16),
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: AppColors.coralRed.withAlpha(20),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: AppColors.coralRed),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.lock_outline_rounded, color: AppColors.coralRed),
                                const SizedBox(width: 10),
                                Expanded(child: Text(_errorMessage!, style: const TextStyle(color: AppColors.navy, fontSize: 13))),
                                TextButton(onPressed: _loadAdminData, child: const Text('Retry')),
                              ],
                            ),
                          ),
                        _buildStatusHeader(),
                        const SizedBox(height: 20),
                        _buildMetricsGrid(),
                        const SizedBox(height: 24),
                        _buildTabSelector(),
                        const SizedBox(height: 16),
                        if (_activeTabIndex == 0) _buildOverviewTab(),
                        if (_activeTabIndex == 1) _buildDoctorsAndServicesTab(),
                        if (_activeTabIndex == 2) _buildSosConsoleTab(),
                        if (_activeTabIndex == 3) _buildUserDirectoryTab(),
                      ],
                    ),
            ),
          ),
          const Positioned(
            left: 18,
            bottom: 24,
            child: VoiceCommandButton(),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusHeader() {
    final openDisputes = _overview['open_disputes'] ?? 0;
    final activeSubs = _overview['active_subscriptions'] ?? 0;
    final capturedPayments = _overview['captured_payments_count'] ?? 0;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [AppColors.navy, Color(0xFF1E3A8A)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: Colors.white.withAlpha(30), borderRadius: BorderRadius.circular(16)),
            child: const Icon(Icons.shield_rounded, color: AppColors.warmAmber, size: 32),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Live PostgreSQL & FastAPI Console',
                  style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 4),
                Text(
                  'Open Disputes: $openDisputes • Active Subscriptions: $activeSubs • Captured Payments: $capturedPayments',
                  style: TextStyle(color: Colors.white.withAlpha(200), fontSize: 12),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMetricsGrid() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final crossAxisCount = constraints.maxWidth > 600 ? 4 : 2;
        return GridView.count(
          crossAxisCount: crossAxisCount,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisSpacing: 12,
          mainAxisSpacing: 12,
          childAspectRatio: 1.5,
          children: [
            _buildStatCard(
              title: 'Total Users',
              value: '${_overview['total_users'] ?? 0}',
              icon: Icons.people_alt_rounded,
              color: AppColors.primaryBlue,
            ),
            _buildStatCard(
              title: 'Senior Citizens',
              value: '${_overview['senior_citizens'] ?? 0}',
              icon: Icons.elderly_rounded,
              color: const Color(0xFF2E7D32),
            ),
            _buildStatCard(
              title: 'Active SOS Alerts',
              value: '${_overview['active_sos_events'] ?? 0}',
              icon: Icons.emergency_rounded,
              color: AppColors.coralRed,
              isAlert: (_overview['active_sos_events'] ?? 0) > 0,
            ),
            _buildStatCard(
              title: 'Pending Caregivers',
              value: '${_overview['pending_caregivers'] ?? 0}',
              icon: Icons.volunteer_activism_rounded,
              color: const Color(0xFFE65100),
            ),
          ],
        );
      },
    );
  }

  Widget _buildStatCard({
    required String title,
    required String value,
    required IconData icon,
    required Color color,
    bool isAlert = false,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: isAlert ? AppColors.coralRed.withAlpha(120) : AppColors.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(fontSize: 12, color: AppColors.textSecondary, fontWeight: FontWeight.w600),
                ),
              ),
              CircleAvatar(
                radius: 14,
                backgroundColor: color.withAlpha(30),
                child: Icon(icon, color: color, size: 16),
              ),
            ],
          ),
          Text(
            value,
            style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: isAlert ? AppColors.coralRed : AppColors.navy),
          ),
        ],
      ),
    );
  }

  Widget _buildTabSelector() {
    final tabs = [
      'Approvals & Moderation',
      'Doctors & Catalog',
      'SOS Safety Console',
      'Users & Ledger',
    ];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: List.generate(tabs.length, (index) {
          final isSelected = _activeTabIndex == index;
          return Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(
              label: Text(tabs[index]),
              selected: isSelected,
              selectedColor: AppColors.primaryBlue,
              labelStyle: TextStyle(
                color: isSelected ? Colors.white : AppColors.navy,
                fontWeight: FontWeight.w700,
                fontSize: 13,
              ),
              onSelected: (val) {
                if (val) setState(() => _activeTabIndex = index);
              },
            ),
          );
        }),
      ),
    );
  }

  Widget _buildOverviewTab() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Pending Caregiver Approvals (${_pendingCaregivers.length})',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.navy),
        ),
        const SizedBox(height: 10),
        if (_pendingCaregivers.isEmpty)
          const Text('No pending caregiver approvals.', style: TextStyle(color: AppColors.textSecondary))
        else
          ..._pendingCaregivers.map((cg) {
            final cgId = cg['id']?.toString() ?? '';
            final cgName = cg['full_name']?.toString() ?? 'Caregiver';
            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                title: Text(cgName, style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: Text('${cg['service_city'] ?? ''} • Status: ${cg['verification_status'] ?? 'pending'}'),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.close_rounded, color: AppColors.coralRed),
                      onPressed: () => _rejectCaregiver(cgId, cgName),
                    ),
                    IconButton(
                      icon: const Icon(Icons.check_circle_rounded, color: AppColors.mintGreen),
                      onPressed: () => _approveCaregiver(cgId),
                    ),
                  ],
                ),
              ),
            );
          }),
        const SizedBox(height: 18),
        Text(
          'Caregiver Roster & Moderation (${_allCaregivers.length})',
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.navy),
        ),
        const SizedBox(height: 8),
        if (_allCaregivers.isEmpty)
          const Text('No registered caregivers found.', style: TextStyle(color: AppColors.textSecondary))
        else
          ..._allCaregivers.map((cg) {
            final cgId = cg['id']?.toString() ?? '';
            final cgName = cg['full_name']?.toString() ?? 'Caregiver';
            final st = (cg['verification_status']?.toString() ?? 'pending').toLowerCase();
            final isSuspended = st == 'suspended' || st == 'rejected';
            return Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                title: Text(cgName, style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text('${cg['service_city'] ?? ''} • Status: ${st.toUpperCase()}'),
                trailing: isSuspended
                    ? ElevatedButton(
                        style: ElevatedButton.styleFrom(backgroundColor: AppColors.mintGreen, foregroundColor: Colors.white),
                        onPressed: () => _reinstateCaregiver(cgId, cgName),
                        child: const Text('Reinstate'),
                      )
                    : OutlinedButton(
                        style: OutlinedButton.styleFrom(foregroundColor: AppColors.coralRed),
                        onPressed: () => _suspendCaregiver(cgId, cgName),
                        child: const Text('Suspend'),
                      ),
              ),
            );
          }),
        const SizedBox(height: 18),
        Text(
          'Platform Disputes (${_disputes.length}) & Bookings (${_bookings.length})',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.navy),
        ),
        const SizedBox(height: 10),
        if (_disputes.isEmpty)
          const Text('No platform disputes reported.', style: TextStyle(color: AppColors.textSecondary))
        else
          ..._disputes.map((d) {
            final disputeId = d['id']?.toString() ?? '';
            final status = d['status']?.toString() ?? 'open';
            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                title: Text('${d['category'] ?? 'Dispute'} ($status)', style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: Text(d['description']?.toString() ?? ''),
                trailing: status == 'open' || status == 'under_review'
                    ? ElevatedButton(
                        onPressed: () => _resolveDispute(disputeId),
                        child: const Text('Resolve'),
                      )
                    : null,
              ),
            );
          }),
        const SizedBox(height: 18),
        Text(
          'Recent Marketplace Bookings (${_bookings.length})',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.navy),
        ),
        const SizedBox(height: 8),
        if (_bookings.isEmpty)
          const Text('No caregiver bookings recorded yet.', style: TextStyle(color: AppColors.textSecondary))
        else
          ..._bookings.take(10).map((b) {
            return Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                leading: const Icon(Icons.calendar_today_rounded, color: AppColors.primaryBlue, size: 20),
                title: Text(
                  '${b['service_title'] ?? b['service_name'] ?? b['booking_type'] ?? 'Care Visit'} (${b['status'] ?? ''})',
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                ),
                subtitle: Text(
                  'Total: INR ${b['total_amount'] ?? 0} • ${b['start_datetime'] ?? ''}',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            );
          }),
      ],
    );
  }

  Widget _buildDoctorsAndServicesTab() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Doctor Directory Verification (${_doctors.length})',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.navy),
        ),
        const SizedBox(height: 10),
        if (_doctors.isEmpty)
          const Text('No doctor profiles found.', style: TextStyle(color: AppColors.textSecondary))
        else
          ..._doctors.map((doc) {
            final docId = doc['id']?.toString() ?? '';
            final name = doc['full_name']?.toString() ?? 'Doctor';
            final isVerified = doc['is_verified'] == true;
            final isActive = doc['is_active'] == true;
            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                title: Text(name, style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: Text(
                  '${doc['specialization'] ?? ''} • License: ${doc['medical_license_number'] ?? ''} • ${isVerified ? 'Verified' : 'Unverified'}',
                ),
                trailing: Wrap(
                  spacing: 6,
                  children: [
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: isVerified ? AppColors.warmAmber : AppColors.mintGreen,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: () => _verifyDoctor(docId, name, !isVerified),
                      child: Text(isVerified ? 'Unverify' : 'Verify'),
                    ),
                    OutlinedButton(
                      onPressed: () => _toggleDoctorActive(docId, name, !isActive),
                      child: Text(isActive ? 'Deactivate' : 'Activate'),
                    ),
                  ],
                ),
              ),
            );
          }),
        const SizedBox(height: 20),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Marketplace Services (${_services.length})',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.navy),
            ),
            ElevatedButton.icon(
              onPressed: _showCreateServiceDialog,
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('New Service'),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (_services.isEmpty)
          const Text('No marketplace services configured.', style: TextStyle(color: AppColors.textSecondary))
        else
          ..._services.map((s) {
            return Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                leading: const Icon(Icons.medical_services_rounded, color: AppColors.primaryBlue),
                title: Text(s['title']?.toString() ?? 'Service', style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text('${s['category'] ?? ''} • INR ${s['base_hourly_rate'] ?? 0}/hr'),
              ),
            );
          }),
      ],
    );
  }

  Widget _buildSosConsoleTab() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Emergency Incidents (${_sosAlerts.length})',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.navy),
        ),
        const SizedBox(height: 12),
        if (_sosAlerts.isEmpty)
          const Text('No SOS events recorded.', style: TextStyle(color: AppColors.textSecondary))
        else
          ..._sosAlerts.map((alert) {
            final status = alert['status']?.toString() ?? 'active';
            final sosId = alert['id']?.toString() ?? '';
            return Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: status == 'active' ? AppColors.coralRed.withAlpha(120) : AppColors.cardBorder,
                ),
              ),
              child: Row(
                children: [
                  CircleAvatar(
                    backgroundColor: status == 'active' ? AppColors.coralRed : AppColors.mintGreen,
                    child: const Icon(Icons.emergency_rounded, color: Colors.white),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${alert['senior_name'] ?? 'Senior'} (${status.toUpperCase()})',
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: AppColors.navy),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          alert['location']?.toString() ?? '',
                          style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  if (status == 'active')
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(backgroundColor: AppColors.mintGreen, foregroundColor: Colors.white),
                      onPressed: () => _resolveSosAlert(sosId),
                      child: const Text('Resolve'),
                    ),
                ],
              ),
            );
          }),
      ],
    );
  }

  Widget _buildUserDirectoryTab() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Registered Users (${_users.length}) • Payments (${_payments.length})',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.navy),
        ),
        const SizedBox(height: 12),
        if (_users.isEmpty)
          const Text('No registered users loaded.', style: TextStyle(color: AppColors.textSecondary))
        else
          Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: AppColors.cardBorder),
            ),
            child: ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: _users.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (context, index) {
                final u = _users[index];
                final uId = u['id']?.toString() ?? '';
                final name = u['full_name']?.toString() ?? 'User';
                final role = u['role']?.toString() ?? '';
                final active = u['is_active'] == true;
                return ListTile(
                  leading: CircleAvatar(
                    backgroundColor: AppColors.primaryLight,
                    child: Text(
                      name.isNotEmpty ? name[0].toUpperCase() : 'U',
                      style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.primaryBlue),
                    ),
                  ),
                  title: Text(name, style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.navy)),
                  subtitle: Text('${u['phone_number'] ?? ''} • Role: $role', style: const TextStyle(fontSize: 12)),
                  trailing: role != 'admin'
                      ? OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: active ? AppColors.coralRed : AppColors.mintGreen,
                          ),
                          onPressed: () => _toggleUserActive(uId, name, !active),
                          child: Text(active ? 'Deactivate' : 'Activate'),
                        )
                      : Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: AppColors.mintGreen.withAlpha(30),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Text(
                            'Admin',
                            style: TextStyle(
                              color: Color(0xFF1B5E20),
                              fontWeight: FontWeight.w700,
                              fontSize: 11,
                            ),
                          ),
                        ),
                );
              },
            ),
          ),
        const SizedBox(height: 18),
        Text(
          'Payment Transactions (${_payments.length})',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.navy),
        ),
        const SizedBox(height: 8),
        if (_payments.isEmpty)
          const Text('No payment transactions recorded yet.', style: TextStyle(color: AppColors.textSecondary))
        else
          ..._payments.take(10).map((p) {
            return Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                leading: const Icon(Icons.payments_rounded, color: AppColors.mintGreen, size: 20),
                title: Text(
                  'INR ${p['amount'] ?? p['amount_inr'] ?? 0} • ${p['status'] ?? ''}',
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                ),
                subtitle: Text(
                  '${p['gateway_provider'] ?? 'razorpay'} • ${p['gateway_order_id'] ?? p['id'] ?? ''}',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            );
          }),
      ],
    );
  }
}
