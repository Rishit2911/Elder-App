import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/utils/auth_navigation_helper.dart';
import '../../core/widgets/circular_sos_button.dart';
import '../../data/models/caregiver_model.dart';
import '../../data/models/user_model.dart';
import '../../data/services/api_service.dart';
import '../../data/services/auth_api_service.dart';
import 'visit_detail_screen.dart';

class CaregiverDashboardScreen extends StatefulWidget {
  const CaregiverDashboardScreen({super.key});

  @override
  State<CaregiverDashboardScreen> createState() => _CaregiverDashboardScreenState();
}

class _CaregiverDashboardScreenState extends State<CaregiverDashboardScreen> {
  final ApiService _api = ApiService();
  final AuthApiService _auth = AuthApiService();

  Map<String, dynamic>? _profileData;
  List<Map<String, dynamic>> _rawBookings = [];
  List<dynamic> _availabilitySlots = [];
  bool _isOnDuty = true;
  bool _isLoading = true;
  String? _errorMessage;
  String _selectedTab = 'active'; // active, pending, history

  @override
  void initState() {
    super.initState();
    _loadCaregiverPortal();
  }

  Future<void> _loadCaregiverPortal() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final profile = await _api.getMyCaregiverProfile();
      final bookingsRes = await _api.getMyCaregiverBookings();
      List<dynamic> slots = [];
      try {
        slots = await _api.getMyCaregiverAvailability();
      } catch (_) {}

      final list = (bookingsRes['bookings'] as List?)
              ?.whereType<Map<String, dynamic>>()
              .toList() ??
          [];

      if (!mounted) return;
      setState(() {
        _profileData = profile;
        _isOnDuty = profile['is_available_for_hire'] == true;
        _rawBookings = list;
        _availabilitySlots = slots;
        _isLoading = false;
      });
    } on SessionExpiredException {
      if (!mounted) return;
      await performSignOut(
        context,
        initialRole: UserRole.caregiver,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = e.toString().replaceFirst('Exception: ', '');
        _isLoading = false;
      });
    }
  }

  Future<void> _toggleAvailability(bool val) async {
    final prev = _isOnDuty;
    setState(() => _isOnDuty = val);
    try {
      final updated = await _api.updateMyCaregiverProfile(isAvailableForHire: val);
      if (!mounted) return;
      setState(() {
        _profileData = updated;
        _isOnDuty = updated['is_available_for_hire'] == true;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isOnDuty = prev);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not update availability: ${e.toString().replaceFirst('Exception: ', '')}'),
          backgroundColor: AppColors.coralRed,
        ),
      );
    }
  }

  Future<void> _handleBookingAction(String bookingId, String action) async {
    try {
      if (action == 'accept') {
        await _api.acceptBooking(bookingId);
      } else if (action == 'reject') {
        await _api.rejectBooking(bookingId, reason: 'Unavailable for requested time');
      } else if (action == 'check_in') {
        await _api.checkInBooking(bookingId);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Booking ${action.replaceAll('_', '-')} succeeded.'),
          backgroundColor: AppColors.mintGreen,
        ),
      );
      await _loadCaregiverPortal();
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

  CareVisitModel _toVisitModel(Map<String, dynamic> b) {
    final startRaw = b['start_datetime']?.toString() ?? '';
    final endRaw = b['end_datetime']?.toString() ?? '';
    final startDt = DateTime.tryParse(startRaw)?.toLocal();
    final endDt = DateTime.tryParse(endRaw)?.toLocal();
    final dateStr = startDt != null
        ? '${startDt.day}/${startDt.month}/${startDt.year}'
        : 'Scheduled';
    final timeStr = (startDt != null && endDt != null)
        ? '${startDt.hour.toString().padLeft(2, '0')}:${startDt.minute.toString().padLeft(2, '0')} - ${endDt.hour.toString().padLeft(2, '0')}:${endDt.minute.toString().padLeft(2, '0')}'
        : startRaw;

    final rawStatus = b['status']?.toString() ?? 'requested';
    final status = rawStatus == 'in_progress'
        ? VisitStatus.inProgress
        : rawStatus == 'completed'
            ? VisitStatus.completed
            : rawStatus == 'cancelled'
                ? VisitStatus.cancelled
                : VisitStatus.upcoming;

    return CareVisitModel(
      id: b['id']?.toString() ?? '',
      seniorId: b['senior_id']?.toString() ?? '',
      seniorName: b['senior_name']?.toString() ?? 'Senior Client',
      address: b['senior_address']?.toString() ?? b['service_address']?.toString() ?? 'Senior Residence',
      scheduledDate: dateStr,
      scheduledTime: timeStr,
      status: status,
      careInstructions: b['special_instructions']?.toString() ??
          '${b['service_title'] ?? 'Care Visit'} • Cash / Pay-After-Service (₹${b['total_amount'] ?? 0})',
      tasks: const [
        CaregiverTask(id: 't1', title: 'Check blood pressure & hydration', category: 'Vitals'),
        CaregiverTask(id: 't2', title: 'Assist with scheduled medications', category: 'Medication'),
        CaregiverTask(id: 't3', title: 'Assisted mobility & companion support', category: 'Mobility'),
      ],
    );
  }

  List<Map<String, dynamic>> get _filteredBookings {
    if (_selectedTab == 'pending') {
      return _rawBookings.where((b) => b['status'] == 'requested').toList();
    }
    if (_selectedTab == 'history') {
      return _rawBookings
          .where((b) => b['status'] == 'completed' || b['status'] == 'cancelled' || b['status'] == 'rejected')
          .toList();
    }
    return _rawBookings
        .where((b) => b['status'] == 'confirmed' || b['status'] == 'in_progress')
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final name = _profileData?['full_name']?.toString() ?? _auth.currentUser?.fullName ?? 'Caregiver';
    final verStatus = (_profileData?['verification_status']?.toString() ?? 'pending').toUpperCase();
    final city = _profileData?['service_city']?.toString() ?? 'Not set';
    final hourlyRate = _profileData?['hourly_rate']?.toString() ?? '0';
    final rating = _profileData?['rating_average']?.toString() ?? '0.0';
    final reviews = _profileData?['total_reviews']?.toString() ?? '0';
    final pendingCount = _rawBookings.where((b) => b['status'] == 'requested').length;
    final activeCount = _rawBookings.where((b) => b['status'] == 'confirmed' || b['status'] == 'in_progress').length;
    final completedCount = _rawBookings.where((b) => b['status'] == 'completed').length;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Caregiver Portal', style: AppTextStyles.titleLarge),
            Text('Verified Caregiver Workspace', style: TextStyle(fontSize: 12, color: AppColors.caregiverRole, fontWeight: FontWeight.w700)),
          ],
        ),
        actions: [
          if (canSwitchPersona())
            IconButton(
              icon: const Icon(Icons.swap_horiz_rounded, color: AppColors.navy),
              tooltip: 'Switch Role',
              onPressed: () {
                showDialog(
                  context: context,
                  builder: (dialogContext) => AlertDialog(
                    title: const Text('Switch Workspace'),
                    content: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: UserRole.values
                          .map(
                            (role) => ListTile(
                              title: Text(role.name.toUpperCase()),
                              onTap: () {
                                Navigator.pop(dialogContext);
                                navigateToProtectedDashboard(
                                  context,
                                  targetRole: role,
                                  replace: true,
                                  isPersonaSwitch: true,
                                );
                              },
                            ),
                          )
                          .toList(),
                    ),
                  ),
                );
              },
            ),
          IconButton(
            icon: const Icon(Icons.refresh_rounded, color: AppColors.primaryBlue),
            tooltip: 'Refresh',
            onPressed: _loadCaregiverPortal,
          ),
          IconButton(
            icon: const Icon(Icons.logout_rounded, color: AppColors.navy),
            tooltip: 'Logout',
            onPressed: () async {
              await performSignOut(
                context,
                initialRole: UserRole.caregiver,
              );
            },
          ),
        ],
      ),
      body: Stack(
        children: [
          RefreshIndicator(
            onRefresh: _loadCaregiverPortal,
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 110),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_isLoading)
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: 40),
                        child: CircularProgressIndicator(color: AppColors.primaryBlue),
                      ),
                    )
                  else ...[
                    if (_errorMessage != null)
                      Container(
                        margin: const EdgeInsets.only(bottom: 14),
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: AppColors.coralRed.withAlpha(20),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: AppColors.coralRed),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.error_outline_rounded, color: AppColors.coralRed),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(_errorMessage!, style: const TextStyle(color: AppColors.navy, fontSize: 13)),
                            ),
                            TextButton(onPressed: _loadCaregiverPortal, child: const Text('Retry')),
                          ],
                        ),
                      ),
                    // Caregiver Profile & Availability Card
                    Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(color: AppColors.cardBorder),
                        boxShadow: [BoxShadow(color: Colors.black.withAlpha(8), blurRadius: 8)],
                      ),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              const CircleAvatar(
                                radius: 30,
                                backgroundColor: AppColors.warmAmberBg,
                                child: Icon(Icons.volunteer_activism_rounded, size: 32, color: AppColors.warmAmber),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: AppColors.navy)),
                                    const SizedBox(height: 2),
                                    Text(
                                      'Verification: $verStatus • Rating: $rating ($reviews reviews)',
                                      style: const TextStyle(fontSize: 12.5, color: AppColors.primaryBlue, fontWeight: FontWeight.w600),
                                    ),
                                    Text(
                                      '$city • ₹$hourlyRate/hr • ${_availabilitySlots.length} availability slot(s)',
                                      style: AppTextStyles.bodySmall,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const Divider(height: 24),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    width: 10,
                                    height: 10,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: _isOnDuty ? AppColors.mintGreen : Colors.grey,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    _isOnDuty ? 'Status: Available for Hire' : 'Status: Off Duty',
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w800,
                                      color: _isOnDuty ? AppColors.mintGreen : AppColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                              Switch(
                                value: _isOnDuty,
                                activeThumbColor: AppColors.mintGreen,
                                onChanged: _toggleAvailability,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    // Summary Chips
                    Row(
                      children: [
                        ChoiceChip(
                          label: Text('Active ($activeCount)'),
                          selected: _selectedTab == 'active',
                          onSelected: (_) => setState(() => _selectedTab = 'active'),
                        ),
                        const SizedBox(width: 8),
                        ChoiceChip(
                          label: Text('Requests ($pendingCount)'),
                          selected: _selectedTab == 'pending',
                          onSelected: (_) => setState(() => _selectedTab = 'pending'),
                        ),
                        const SizedBox(width: 8),
                        ChoiceChip(
                          label: Text('History ($completedCount)'),
                          selected: _selectedTab == 'history',
                          onSelected: (_) => setState(() => _selectedTab = 'history'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    if (_filteredBookings.isEmpty)
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(24),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: AppColors.cardBorder),
                        ),
                        child: const Column(
                          children: [
                            Icon(Icons.event_available_rounded, size: 40, color: AppColors.textLight),
                            SizedBox(height: 8),
                            Text(
                              'No caregiver bookings in this view.',
                              style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.textSecondary),
                            ),
                          ],
                        ),
                      )
                    else
                      ..._filteredBookings.map((b) {
                        final visit = _toVisitModel(b);
                        final bookingId = b['id']?.toString() ?? '';
                        final status = b['status']?.toString() ?? 'requested';
                        return Container(
                          margin: const EdgeInsets.only(bottom: 16),
                          padding: const EdgeInsets.all(18),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(22),
                            border: Border.all(color: AppColors.cardBorder),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const CircleAvatar(
                                    radius: 20,
                                    backgroundColor: AppColors.primaryLight,
                                    child: Icon(Icons.person_rounded, color: AppColors.primaryBlue),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(visit.seniorName, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.navy)),
                                        Text('${visit.scheduledDate} • ${visit.scheduledTime}', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.primaryBlue)),
                                      ],
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                    decoration: BoxDecoration(color: AppColors.cyanBg, borderRadius: BorderRadius.circular(8)),
                                    child: Text(status.toUpperCase(), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: AppColors.cyanAccent)),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  const Icon(Icons.location_on_rounded, size: 16, color: AppColors.textSecondary),
                                  const SizedBox(width: 6),
                                  Expanded(child: Text(visit.address, style: AppTextStyles.bodySmall)),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Text(visit.careInstructions, style: const TextStyle(fontSize: 12.5, color: AppColors.navyMuted)),
                              const SizedBox(height: 14),
                              if (status == 'requested')
                                Row(
                                  children: [
                                    Expanded(
                                      child: OutlinedButton(
                                        onPressed: () => _handleBookingAction(bookingId, 'reject'),
                                        child: const Text('Decline'),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: ElevatedButton(
                                        style: ElevatedButton.styleFrom(backgroundColor: AppColors.mintGreen, foregroundColor: Colors.white),
                                        onPressed: () => _handleBookingAction(bookingId, 'accept'),
                                        child: const Text('Accept Shift'),
                                      ),
                                    ),
                                  ],
                                )
                              else if (status == 'confirmed')
                                SizedBox(
                                  width: double.infinity,
                                  child: ElevatedButton.icon(
                                    style: ElevatedButton.styleFrom(backgroundColor: AppColors.primaryBlue, foregroundColor: Colors.white),
                                    onPressed: () => _handleBookingAction(bookingId, 'check_in'),
                                    icon: const Icon(Icons.login_rounded, size: 16),
                                    label: const Text('Check In to Start Visit'),
                                  ),
                                )
                              else if (status == 'in_progress')
                                SizedBox(
                                  width: double.infinity,
                                  child: ElevatedButton.icon(
                                    style: ElevatedButton.styleFrom(backgroundColor: AppColors.mintGreen, foregroundColor: Colors.white),
                                    onPressed: () async {
                                      await Navigator.push(
                                        context,
                                        MaterialPageRoute(builder: (_) => VisitDetailScreen(visit: visit)),
                                      );
                                      await _loadCaregiverPortal();
                                    },
                                    icon: const Icon(Icons.assignment_turned_in_rounded, size: 16),
                                    label: const Text('Submit Visit Report & Check Out'),
                                  ),
                                ),
                            ],
                          ),
                        );
                      }),
                  ],
                ],
              ),
            ),
          ),
          const Positioned(
            right: 18,
            bottom: 30,
            child: CircularSOSButton(),
          ),
        ],
      ),
    );
  }
}
