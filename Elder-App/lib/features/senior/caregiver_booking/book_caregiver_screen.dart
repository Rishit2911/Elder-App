import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/voice_navigation_helper.dart';
import '../../../core/utils/location_discovery_helper.dart';
import '../../../core/widgets/circular_sos_button.dart';
import '../../../core/widgets/custom_button.dart';
import '../../../data/models/user_model.dart';
import '../../../data/services/api_service.dart';
import '../../../data/services/auth_api_service.dart';

class BookCaregiverScreen extends StatefulWidget {
  const BookCaregiverScreen({super.key});

  @override
  State<BookCaregiverScreen> createState() => _BookCaregiverScreenState();
}

class _BookCaregiverScreenState extends State<BookCaregiverScreen> {
  final ApiService _api = ApiService();
  final AuthApiService _auth = AuthApiService();
  String _selectedCareType = 'Daily Living & Mobility';
  String _selectedDuration = '4 Hours / Day';
  final TextEditingController _specialNotesController = TextEditingController();

  List<Map<String, dynamic>> _liveCaregivers = [];
  List<Map<String, dynamic>> _liveServices = [];
  List<Map<String, dynamic>> _myBookings = [];
  int _selectedCaregiverIndex = 0;
  bool _isLoading = true;
  bool _isSubmitting = false;

  final List<String> _fallbackCareTypes = [
    'Daily Living & Mobility',
    'Post-Surgery Nursing Care',
    'Dementia & Memory Support',
    'Night-time Attendant',
    'Companionship & Meal Prep',
  ];

  final List<String> durations = [
    '2 Hours / Day',
    '4 Hours / Day',
    '8 Hours / Day',
    '24x7 Live-in Care',
  ];

  @override
  void initState() {
    super.initState();
    _loadMarketplaceData();
  }

  Future<void> _loadMarketplaceData() async {
    setState(() => _isLoading = true);
    try {
      final loc = await LocationDiscoveryHelper.getLocalSavedLocation();
      String? city;
      if (loc != null && loc.locationQuery != null) {
        city = loc.locationQuery!.split(',').first.trim();
      }

      final cgRes = await _api.searchCaregivers(city: city).catchError((_) => <String, dynamic>{});
      final cgList = cgRes['caregivers'];
      final svcList = await _api.getServices().catchError((_) => <dynamic>[]);
      final myRes = _auth.isAuthenticated
          ? await _api.getMyBookings().catchError((_) => <String, dynamic>{})
          : <String, dynamic>{};
      final bookingsList = myRes['bookings'] ?? myRes['items'] ?? [];
      if (!mounted) return;
      setState(() {
        if (cgList is List) {
          _liveCaregivers = cgList.whereType<Map<String, dynamic>>().toList();
          if (_selectedCaregiverIndex >= _liveCaregivers.length) {
            _selectedCaregiverIndex = 0;
          }
        }
        if (svcList.isNotEmpty) {
          _liveServices = svcList.whereType<Map<String, dynamic>>().toList();
          if (_liveServices.first['title'] != null) {
            _selectedCareType = _liveServices.first['title'].toString();
          }
        }
        if (bookingsList is List) {
          _myBookings = bookingsList.whereType<Map<String, dynamic>>().toList();
        }
        _isLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  void dispose() {
    _specialNotesController.dispose();
    super.dispose();
  }

  Future<void> _submitCareRequest() async {
    setState(() => _isSubmitting = true);
    bool synced = false;
    String? bookingRef;
    String? errorMsg;

    final hours = _selectedDuration.startsWith('2 Hours')
        ? 2
        : _selectedDuration.startsWith('8 Hours')
            ? 8
            : _selectedDuration.startsWith('24')
                ? 24
                : 4;
    final startDt = DateTime.now().toUtc().add(const Duration(hours: 2));
    final endDt = startDt.add(Duration(hours: hours));

    String seniorId = _auth.currentUser?.id ?? '';
    if (_auth.currentUser?.role == UserRole.family || _auth.currentUser?.role == UserRole.admin) {
      try {
        final famRes = await _api.getFamilyLinks();
        final rawLinks = famRes['links'] ?? famRes['relationships'] ?? famRes['data'] ?? [];
        if (rawLinks is List && rawLinks.isNotEmpty) {
          final first = rawLinks.whereType<Map<String, dynamic>>().firstOrNull;
          final linkedSeniorId = first?['seniorId']?.toString() ?? first?['senior_id']?.toString() ?? '';
          if (linkedSeniorId.isNotEmpty) {
            seniorId = linkedSeniorId;
          }
        }
      } catch (_) {}
    }
    final cgId = _liveCaregivers.isNotEmpty
        ? _liveCaregivers[_selectedCaregiverIndex]['id']?.toString() ?? ''
        : '';
    String svcId = '';
    if (_liveServices.isNotEmpty) {
      final matched = _liveServices.firstWhere(
        (s) => s['title']?.toString() == _selectedCareType,
        orElse: () => _liveServices.first,
      );
      svcId = matched['id']?.toString() ?? '';
    }

    if (seniorId.isNotEmpty && cgId.isNotEmpty && svcId.isNotEmpty) {
      try {
        final res = await _api.createCaregiverBooking(
          seniorId: seniorId,
          caregiverId: cgId,
          serviceId: svcId,
          startDatetime: startDt.toIso8601String(),
          endDatetime: endDt.toIso8601String(),
          specialInstructions: _specialNotesController.text.trim(),
        );
        synced = true;
        bookingRef = res['id']?.toString();
      } catch (e) {
        errorMsg = e.toString().replaceFirst('Exception: ', '');
      }
    } else {
      errorMsg = 'Please sign in and wait for an approved caregiver and service to load.';
    }

    if (!mounted) return;
    setState(() => _isSubmitting = false);
    if (!synced) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not create booking: ${errorMsg ?? 'Unknown error'}'),
          backgroundColor: AppColors.coralRed,
        ),
      );
      return;
    }

    await _loadMarketplaceData();
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Row(
          children: [
            Icon(Icons.volunteer_activism_rounded, color: AppColors.primaryBlue),
            SizedBox(width: 10),
            Text('Booking Requested', style: AppTextStyles.titleMedium),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Your caregiver booking has been created.', style: AppTextStyles.bodyMedium),
            const SizedBox(height: 10),
            Text('Care Type: $_selectedCareType', style: const TextStyle(fontWeight: FontWeight.w700)),
            Text('Duration: $_selectedDuration', style: const TextStyle(fontWeight: FontWeight.w700)),
            const Text(
              'Settlement: Cash / Pay-After-Service',
              style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.mintGreen),
            ),
            if (bookingRef != null) ...[
              const SizedBox(height: 4),
              Text(
                'Booking Ref: ${bookingRef.substring(0, bookingRef.length >= 8 ? 8 : bookingRef.length)}...',
                style: const TextStyle(fontSize: 12, color: AppColors.primaryBlue),
              ),
            ],
          ],
        ),
        actions: [
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.primaryBlue),
            onPressed: () => Navigator.pop(ctx),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Future<void> _cancelExistingBooking(String bookingId) async {
    try {
      await _api.cancelBooking(bookingId, reason: 'Cancelled by senior in app');
      await _loadMarketplaceData();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Booking cancelled cleanly.'), backgroundColor: AppColors.mintGreen),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Cancel failed: ${e.toString().replaceFirst('Exception: ', '')}'), backgroundColor: AppColors.coralRed),
      );
    }
  }

  Future<void> _rescheduleBookingNextDay(Map<String, dynamic> b) async {
    final bookingId = b['id']?.toString() ?? '';
    if (bookingId.isEmpty) return;
    final start = DateTime.now().toUtc().add(const Duration(days: 1, hours: 2));
    final end = start.add(const Duration(hours: 2));
    try {
      await _api.rescheduleBooking(
        bookingId: bookingId,
        newStartDatetime: start.toIso8601String(),
        newEndDatetime: end.toIso8601String(),
        reason: 'Rescheduled from app',
      );
      await _loadMarketplaceData();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Reschedule request sent to caregiver.'), backgroundColor: AppColors.primaryBlue),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Reschedule failed: ${e.toString().replaceFirst('Exception: ', '')}'), backgroundColor: AppColors.coralRed),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final careTypes = _liveServices.isNotEmpty
        ? _liveServices.map((s) => s['title']?.toString() ?? 'Care Visit').toList()
        : _fallbackCareTypes;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Book a Caregiver', style: AppTextStyles.titleLarge),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: Stack(
        children: [
          SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 100),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: AppColors.warmAmberBg,
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(color: AppColors.warmAmber.withAlpha(60)),
                  ),
                  child: const Row(
                    children: [
                      CircleAvatar(
                        backgroundColor: AppColors.warmAmber,
                        radius: 24,
                        child: Icon(Icons.verified_user_rounded, color: Colors.white, size: 26),
                      ),
                      SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Verified Caregiver Marketplace',
                              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.navy),
                            ),
                            SizedBox(height: 3),
                            Text(
                              'Cash / Pay-After-Service verified elder care assistants.',
                              style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                const Text(
                  'Select Verified Caregiver',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.navy),
                ),
                const SizedBox(height: 10),
                if (_isLoading)
                  const Center(child: Padding(padding: EdgeInsets.all(20), child: CircularProgressIndicator()))
                else if (_liveCaregivers.isEmpty)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: AppColors.cardBorder),
                    ),
                    child: const Text(
                      'No approved caregivers available from backend yet. Pull to refresh or check back soon.',
                      style: TextStyle(color: AppColors.textSecondary),
                    ),
                  )
                else
                  ...List.generate(_liveCaregivers.length, (index) {
                    final cg = _liveCaregivers[index];
                    final isSelected = index == _selectedCaregiverIndex;
                    return GestureDetector(
                      onTap: () => setState(() => _selectedCaregiverIndex = index),
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: isSelected ? AppColors.primaryLight : Colors.white,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: isSelected ? AppColors.primaryBlue : AppColors.cardBorder,
                            width: isSelected ? 1.8 : 1.0,
                          ),
                        ),
                        child: Row(
                          children: [
                            const CircleAvatar(
                              radius: 24,
                              backgroundColor: AppColors.primaryLight,
                              child: Icon(Icons.person_rounded, color: AppColors.primaryBlue),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    cg['full_name']?.toString() ?? 'Verified Caregiver',
                                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AppColors.navy),
                                  ),
                                  Text(
                                    '${cg['service_city'] ?? 'City'} • ${cg['experience_years'] ?? 1} yrs exp • INR ${cg['hourly_rate'] ?? 250}/hr',
                                    style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
                                  ),
                                ],
                              ),
                            ),
                            if (isSelected) const Icon(Icons.check_circle_rounded, color: AppColors.primaryBlue),
                          ],
                        ),
                      ),
                    );
                  }),
                const SizedBox(height: 18),
                const Text(
                  'Select Care Plan Type',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.navy),
                ),
                const SizedBox(height: 8),
                ...careTypes.map((type) {
                  final isSelected = _selectedCareType == type;
                  return InkWell(
                    onTap: () => setState(() => _selectedCareType = type),
                    borderRadius: BorderRadius.circular(14),
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(
                        color: isSelected ? AppColors.primaryLight : Colors.white,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: isSelected ? AppColors.primaryBlue : AppColors.cardBorder,
                          width: isSelected ? 1.8 : 1.0,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            isSelected ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                            color: isSelected ? AppColors.primaryBlue : AppColors.textLight,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              type,
                              style: TextStyle(
                                fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                                color: AppColors.navy,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }),
                const SizedBox(height: 16),
                const Text(
                  'Required Shift Duration',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.navy),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: durations.map((dur) {
                    final isSelected = _selectedDuration == dur;
                    return ChoiceChip(
                      label: Text(dur),
                      selected: isSelected,
                      selectedColor: AppColors.primaryBlue,
                      labelStyle: TextStyle(
                        color: isSelected ? Colors.white : AppColors.navy,
                        fontWeight: FontWeight.w700,
                      ),
                      onSelected: (selected) {
                        if (selected) setState(() => _selectedDuration = dur);
                      },
                    );
                  }).toList(),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _specialNotesController,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Special Care Instructions (Optional)',
                    hintText: 'Mobility notes, meal timing, language preference...',
                  ),
                ),
                const SizedBox(height: 20),
                CustomButton(
                  label: 'Request Caregiver Booking',
                  icon: Icons.send_rounded,
                  isLoading: _isSubmitting,
                  height: 56,
                  borderRadius: 18,
                  onPressed: _submitCareRequest,
                ),
                const SizedBox(height: 24),
                Text(
                  'My Caregiver Bookings (${_myBookings.length})',
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.navy),
                ),
                const SizedBox(height: 8),
                if (_myBookings.isEmpty)
                  const Text('No caregiver bookings yet.', style: TextStyle(color: AppColors.textSecondary))
                else
                  ..._myBookings.map((b) {
                    final bId = b['id']?.toString() ?? '';
                    final bStatus = b['status']?.toString() ?? 'requested';
                    final canModify = bStatus == 'requested' || bStatus == 'confirmed';
                    return Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${b['service_title'] ?? b['service_name'] ?? 'Care Visit'} — ${bStatus.toUpperCase()}',
                              style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.navy),
                            ),
                            const SizedBox(height: 4),
                            Text('Total: INR ${b['total_amount'] ?? 0} (Cash / Pay-After-Service)', style: const TextStyle(fontSize: 12.5)),
                            if (canModify && bId.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  OutlinedButton(
                                    onPressed: () => _rescheduleBookingNextDay(b),
                                    child: const Text('Reschedule +1d'),
                                  ),
                                  const SizedBox(width: 8),
                                  TextButton(
                                    onPressed: () => _cancelExistingBooking(bId),
                                    style: TextButton.styleFrom(foregroundColor: AppColors.coralRed),
                                    child: const Text('Cancel'),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    );
                  }),
              ],
            ),
          ),
          const Positioned(
            left: 18,
            bottom: 30,
            child: VoiceCommandButton(),
          ),
          const Positioned(
            right: 20,
            bottom: 30,
            child: CircularSOSButton(),
          ),
        ],
      ),
    );
  }
}
