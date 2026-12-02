import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';
import '../../data/models/user_model.dart';
import '../../data/services/api_service.dart';
import '../../data/services/auth_api_service.dart';
import '../auth/login_screen.dart';

class AdminDashboardScreen extends StatefulWidget {
  const AdminDashboardScreen({super.key});

  @override
  State<AdminDashboardScreen> createState() => _AdminDashboardScreenState();
}

class _AdminDashboardScreenState extends State<AdminDashboardScreen> {
  final AuthApiService _authApi = AuthApiService();
  final ApiService _api = ApiService();

  int _activeTabIndex = 0;
  bool _isLoading = true;
  String? _errorMessage;

  Map<String, dynamic> _overview = {};
  List<Map<String, dynamic>> _pendingCaregivers = [];
  List<Map<String, dynamic>> _sosAlerts = [];
  List<Map<String, dynamic>> _bookings = [];
  List<Map<String, dynamic>> _disputes = [];
  List<Map<String, dynamic>> _payments = [];
  List<Map<String, dynamic>> _users = [];

  @override
  void initState() {
    super.initState();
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

      if (!mounted) return;
      setState(() {
        _overview = overview;
        _pendingCaregivers = (pendingRes['pending_caregivers'] as List?)?.whereType<Map<String, dynamic>>().toList() ?? [];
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

  Future<void> _rejectCaregiver(String caregiverId) async {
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

  Future<void> _resolveSosAlert(String sosId) async {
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
      body: RefreshIndicator(
        onRefresh: _loadAdminData,
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 40),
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
                    if (_activeTabIndex == 1) _buildSosConsoleTab(),
                    if (_activeTabIndex == 2) _buildUserDirectoryTab(),
                  ],
                ),
        ),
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
    final tabs = ['Approvals & Disputes', 'SOS Safety Console', 'Users & Ledger'];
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
            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                title: Text(cg['full_name']?.toString() ?? 'Caregiver', style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: Text('${cg['service_city'] ?? ''} • Status: ${cg['verification_status'] ?? 'pending'}'),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.close_rounded, color: AppColors.coralRed),
                      onPressed: () => _rejectCaregiver(cgId),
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
                  trailing: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: active ? AppColors.mintGreen.withAlpha(30) : Colors.grey.withAlpha(30),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      active ? 'Active' : 'Inactive',
                      style: TextStyle(
                        color: active ? const Color(0xFF1B5E20) : AppColors.textSecondary,
                        fontWeight: FontWeight.w700,
                        fontSize: 11,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}
