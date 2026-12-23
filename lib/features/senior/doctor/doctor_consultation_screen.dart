import 'dart:async';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/utils/external_action_helper.dart';
import '../../../core/utils/location_discovery_helper.dart';
import '../../../core/utils/voice_navigation_helper.dart';
import '../../../core/widgets/circular_sos_button.dart';
import '../../../data/models/sos_contact_model.dart';
import '../../../data/services/api_service.dart';

class DoctorConsultationScreen extends StatefulWidget {
  final ApiService? apiService;
  final Future<Position> Function()? locationProvider;
  final Future<bool> Function()? locationServiceEnabledCheck;
  final Future<LocationPermission> Function()? permissionCheck;
  final Future<LocationPermission> Function()? permissionRequest;

  const DoctorConsultationScreen({
    super.key,
    this.apiService,
    this.locationProvider,
    this.locationServiceEnabledCheck,
    this.permissionCheck,
    this.permissionRequest,
  });

  @override
  State<DoctorConsultationScreen> createState() => _DoctorConsultationScreenState();
}

class _DoctorConsultationScreenState extends State<DoctorConsultationScreen> {
  late final ApiService _api;
  final TextEditingController _manualLocationCtrl = TextEditingController();

  List<DoctorModel> _doctors = [];
  List<Map<String, dynamic>> _appointments = [];
  Map<String, dynamic>? _familyDoctor;
  bool _isLoading = true;
  String? _errorMessage;
  String? _locationNotice;
  String? _resolvedLocationLabel;
  double? _activeLat;
  double? _activeLng;

  bool get _hasTestHooks =>
      widget.locationProvider != null ||
      widget.locationServiceEnabledCheck != null ||
      widget.permissionCheck != null ||
      widget.permissionRequest != null;

  @override
  void initState() {
    super.initState();
    _api = widget.apiService ?? ApiService();
    _loadDoctorsWithLocation();
  }

  @override
  void dispose() {
    _manualLocationCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadDoctorsWithLocation() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _locationNotice = null;
    });

    await _loadHeaderData();

    final resolution = await LocationDiscoveryHelper.resolveLocation(
      api: _api,
      locationProvider: widget.locationProvider,
      locationServiceEnabledCheck: widget.locationServiceEnabledCheck,
      permissionCheck: widget.permissionCheck,
      permissionRequest: widget.permissionRequest,
      allowSavedFallback: true,
    );

    _activeLat = resolution.latitude;
    _activeLng = resolution.longitude;
    _locationNotice = resolution.notice;

    if (!resolution.hasUsableLocation) {
      if (mounted) {
        setState(() {
          _doctors = [];
          _isLoading = false;
        });
      }
      return;
    }

    await _fetchDoctors(
      latitude: resolution.latitude,
      longitude: resolution.longitude,
      locationQuery: resolution.hasCoordinates ? null : resolution.locationQuery,
    );
  }

  Future<void> _loadHeaderData() async {
    try {
      final famRes = await _api.getFamilyDoctor();
      if (famRes['has_family_doctor'] == true && famRes['doctor'] is Map<String, dynamic>) {
        _familyDoctor = famRes['doctor'] as Map<String, dynamic>;
      }
    } catch (_) {}

    try {
      final apptRes = await _api.getClinicAppointments();
      if (apptRes['appointments'] is List) {
        _appointments = (apptRes['appointments'] as List)
            .whereType<Map<String, dynamic>>()
            .toList();
      }
    } catch (_) {}
  }

  Future<void> _searchManualLocation() async {
    final query = _manualLocationCtrl.text.trim();
    if (query.length < 2) {
      setState(() {
        _errorMessage = 'Please enter at least 2 characters for your city, locality, or pincode.';
      });
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _activeLat = null;
      _activeLng = null;
      _locationNotice = 'Showing doctors & clinics near "$query"';
    });

    await _fetchDoctors(locationQuery: query, manualSearchQuery: query);
  }

  Future<void> _fetchDoctors({
    double? latitude,
    double? longitude,
    String? locationQuery,
    String? manualSearchQuery,
  }) async {
    try {
      final res = await _api.getDoctors(
        latitude: latitude,
        longitude: longitude,
        locationQuery: locationQuery,
        radiusKm: 10.0,
      );

      final queryCoords = res['query_coordinates'];
      final resolvedLat = (queryCoords is Map ? (queryCoords['latitude'] as num?)?.toDouble() : null) ?? latitude;
      final resolvedLng = (queryCoords is Map ? (queryCoords['longitude'] as num?)?.toDouble() : null) ?? longitude;
      final resolvedLabel = res['resolved_location']?.toString() ?? res['resolved_city']?.toString();

      if (!_hasTestHooks && manualSearchQuery != null && resolvedLat != null && resolvedLng != null) {
        unawaited(LocationDiscoveryHelper.saveLocalLocation(
          latitude: resolvedLat,
          longitude: resolvedLng,
          locationQuery: manualSearchQuery,
          resolvedLabel: resolvedLabel,
        ));
        unawaited(_api.saveUserLocation(
          latitude: resolvedLat,
          longitude: resolvedLng,
          locationQuery: manualSearchQuery,
          city: res['resolved_city']?.toString(),
        ));
      }

      if (res['doctors'] != null && res['doctors'] is List) {
        final list = (res['doctors'] as List).whereType<Map<String, dynamic>>().map((d) {
          final days = d['available_days']?.toString() ?? 'Mon–Sat';
          final hours = d['available_hours']?.toString() ?? 'Call clinic for timings';
          final feeVal = d['consultation_fee'];
          final isVerifiedPlatform = d['is_platform_verified'] == true;
          final canBook = d['can_book_in_app'] ?? isVerifiedPlatform;
          final rawPhone = d['contact_phone']?.toString().trim() ?? '';

          return DoctorModel(
            id: d['id']?.toString() ?? 'doc-1',
            name: d['full_name']?.toString() ?? d['name']?.toString() ?? 'Medical Specialist',
            specialty: d['specialization']?.toString() ?? 'General Medicine',
            hospital: d['clinic_address']?.toString() ??
                d['hospital_affiliation']?.toString() ??
                'Medical Clinic',
            experience: d['qualifications']?.toString() ?? 'MBBS, MD',
            consultationFee: feeVal is num ? '₹${feeVal.toInt()}' : 'Call clinic',
            availableTime: '$days • $hours',
            rating: (d['rating_average'] as num?)?.toDouble() ??
                (d['rating'] as num?)?.toDouble() ??
                0.0,
            phone: rawPhone,
            latitude: (d['latitude'] as num?)?.toDouble(),
            longitude: (d['longitude'] as num?)?.toDouble(),
            distanceKm: (d['distance_km'] as num?)?.toDouble(),
            sourceProvider: d['source']?.toString(),
            canBookInApp: canBook == true,
            isPlatformVerified: isVerifiedPlatform,
          );
        }).toList();

        if (mounted) {
          setState(() {
            _doctors = list;
            _activeLat = resolvedLat;
            _activeLng = resolvedLng;
            _resolvedLocationLabel = resolvedLabel;
            _locationNotice = res['provider_notice']?.toString() ?? _locationNotice;
            _isLoading = false;
            _errorMessage = null;
          });
          return;
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _doctors = [];
          _isLoading = false;
          _errorMessage = e.toString().replaceFirst('Exception: ', '');
        });
      }
      return;
    }

    if (mounted) {
      setState(() {
        _doctors = [];
        _isLoading = false;
      });
    }
  }

  void _bookDoctor(BuildContext context, DoctorModel doctor) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        titlePadding: const EdgeInsets.fromLTRB(20, 14, 8, 4),
        title: Row(
          children: [
            const Icon(Icons.local_hospital_rounded, color: AppColors.primaryBlue),
            const SizedBox(width: 10),
            const Expanded(
              child: Text('Clinic Contact & Hours', style: AppTextStyles.titleMedium),
            ),
            IconButton(
              tooltip: 'Close',
              icon: const Icon(Icons.close_rounded, color: AppColors.textSecondary),
              onPressed: () => Navigator.pop(ctx),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Direct clinic contact information:', style: AppTextStyles.bodyMedium),
            const SizedBox(height: 6),
            Text(doctor.name, style: AppTextStyles.titleMedium.copyWith(color: AppColors.navy)),
            Text('${doctor.specialty} • ${doctor.experience}', style: AppTextStyles.bodySmall),
            const SizedBox(height: 10),
            Text('Clinic: ${doctor.hospital}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text(
              doctor.phone.trim().isNotEmpty ? 'Phone: ${doctor.phone}' : 'Phone: Not listed by clinic',
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.primaryBlue),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.primaryLight,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  const Icon(Icons.access_time_filled_rounded, size: 18, color: AppColors.primaryBlue),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      doctor.availableTime,
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.mintGreen),
            onPressed: () {
              Navigator.pop(ctx);
              ExternalActionHelper.launchMapsDirections(
                context,
                latitude: doctor.latitude,
                longitude: doctor.longitude,
                address: doctor.hospital,
                label: doctor.name,
              );
            },
            icon: const Icon(Icons.directions_rounded, size: 18),
            label: const Text('Directions'),
          ),
          if (doctor.phone.trim().isNotEmpty)
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: AppColors.primaryBlue),
              onPressed: () {
                Navigator.pop(ctx);
                ExternalActionHelper.launchPhoneCall(
                  context,
                  doctor.phone,
                  contactName: doctor.name,
                );
              },
              icon: const Icon(Icons.call_rounded, size: 18),
              label: const Text('Call Clinic'),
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
        title: const Text('Doctor Directory', style: AppTextStyles.titleLarge),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded),
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          IconButton(
            tooltip: 'Use Current GPS',
            icon: const Icon(Icons.my_location_rounded, color: AppColors.primaryBlue),
            onPressed: _loadDoctorsWithLocation,
          ),
        ],
      ),
      body: Stack(
        children: [
          SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 100),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Doctor banner illustration
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppColors.softLavenderBg,
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(color: AppColors.softLavender.withAlpha(40)),
                  ),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(16),
                        child: Image.asset(
                          'assets/images/doctor_illustration.png',
                          width: 80,
                          height: 80,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const Icon(
                            Icons.medical_services_rounded,
                            size: 60,
                            color: AppColors.primaryBlue,
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Location-Aware Doctor Finder',
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w800,
                                color: AppColors.navy,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              _activeLat != null && _activeLng != null
                                  ? '${_resolvedLocationLabel != null && _resolvedLocationLabel!.isNotEmpty ? '$_resolvedLocationLabel • ' : ''}'
                                      'GPS: ${_activeLat!.toStringAsFixed(4)}, ${_activeLng!.toStringAsFixed(4)}'
                                  : 'Search your city, locality, or pincode below to see nearby doctors & clinics.',
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 14),

                // Manual location fallback / search bar
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _manualLocationCtrl,
                        textInputAction: TextInputAction.search,
                        onSubmitted: (_) => _searchManualLocation(),
                        decoration: InputDecoration(
                          hintText: 'Enter city, area, or pincode (e.g. Bandra Mumbai)',
                          prefixIcon: const Icon(Icons.search_rounded),
                          filled: true,
                          fillColor: Colors.white,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: const BorderSide(color: AppColors.cardBorder),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primaryBlue,
                        foregroundColor: Colors.white,
                        minimumSize: const Size(86, 48),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                      onPressed: _isLoading ? null : _searchManualLocation,
                      child: const Text('Search'),
                    ),
                  ],
                ),

                if (_locationNotice != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.warmAmberBg,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppColors.warmAmber),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.my_location_rounded, color: AppColors.warmAmber),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _locationNotice!,
                            style: const TextStyle(fontSize: 12.5, color: AppColors.navy, fontWeight: FontWeight.w600),
                          ),
                        ),
                        TextButton(
                          onPressed: _loadDoctorsWithLocation,
                          child: const Text('Retry GPS'),
                        ),
                      ],
                    ),
                  ),
                ],

                if (_familyDoctor != null) ...[
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppColors.mintBg,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: AppColors.mintGreen.withAlpha(80)),
                    ),
                    child: Row(
                      children: [
                        const CircleAvatar(
                          backgroundColor: AppColors.mintGreen,
                          child: Icon(Icons.favorite_rounded, color: Colors.white, size: 20),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Designated Family Doctor',
                                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: Color(0xFF1B5E20)),
                              ),
                              Text(
                                '${_familyDoctor!['name'] ?? 'Family Physician'} • ${_familyDoctor!['phone'] ?? _familyDoctor!['phone_number'] ?? ''}',
                                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: AppColors.navy),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Call Family Doctor',
                          icon: const Icon(Icons.call_rounded, color: AppColors.mintGreen),
                          onPressed: () {
                            ExternalActionHelper.launchPhoneCall(
                              context,
                              (_familyDoctor!['phone'] ?? _familyDoctor!['phone_number'])?.toString(),
                              contactName: _familyDoctor!['name']?.toString() ?? 'Family Doctor',
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ],

                const SizedBox(height: 20),

                Text(
                  _activeLat != null ? 'Doctors & Clinics Near You' : 'Available Doctors',
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: AppColors.navy,
                  ),
                ),
                const SizedBox(height: 12),

                if (_isLoading)
                  const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator()))
                else if (_errorMessage != null)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: AppColors.coralRed.withAlpha(80)),
                    ),
                    child: Column(
                      children: [
                        const Icon(Icons.cloud_off_rounded, size: 36, color: AppColors.coralRed),
                        const SizedBox(height: 8),
                        Text(
                          _errorMessage!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: AppColors.navy, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 10),
                        ElevatedButton.icon(
                          onPressed: _loadDoctorsWithLocation,
                          icon: const Icon(Icons.refresh_rounded),
                          label: const Text('Retry'),
                        ),
                      ],
                    ),
                  )
                else if (_doctors.isEmpty)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: AppColors.cardBorder),
                    ),
                    child: const Text(
                      'No doctors or clinics found for this location. Try searching a nearby city or locality above.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppColors.textSecondary, fontWeight: FontWeight.w600),
                    ),
                  )
                else
                  ..._doctors.map((doc) {
                  return Container(
                    margin: const EdgeInsets.only(bottom: 14),
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: AppColors.cardBorder),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withAlpha(10),
                          blurRadius: 8,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            CircleAvatar(
                              radius: 26,
                              backgroundColor: AppColors.primaryLight,
                              child: const Icon(
                                Icons.person_rounded,
                                color: AppColors.primaryBlue,
                                size: 30,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    doc.name,
                                    style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w800,
                                      color: AppColors.navy,
                                    ),
                                  ),
                                  Text(
                                    doc.specialty,
                                    style: const TextStyle(
                                      fontSize: 13,
                                      color: AppColors.primaryBlue,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    doc.hospital,
                                    style: AppTextStyles.bodySmall,
                                  ),
                                  const SizedBox(height: 4),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 4,
                                    children: [
                                      if (doc.distanceKm != null)
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                          decoration: BoxDecoration(
                                            color: AppColors.cyanBg,
                                            borderRadius: BorderRadius.circular(8),
                                          ),
                                          child: Text(
                                            '${doc.distanceKm!.toStringAsFixed(1)} km away',
                                            style: const TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w700,
                                              color: AppColors.cyanAccent,
                                            ),
                                          ),
                                        ),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                        decoration: BoxDecoration(
                                          color: doc.isPlatformVerified ? AppColors.mintBg : AppColors.primaryLight,
                                          borderRadius: BorderRadius.circular(8),
                                        ),
                                        child: Text(
                                          doc.isPlatformVerified ? 'Verified Specialist' : 'Nearby Clinic',
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            color: doc.isPlatformVerified ? const Color(0xFF1B5E20) : AppColors.primaryBlue,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            if (doc.rating > 0)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: AppColors.warmAmberBg,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Row(
                                  children: [
                                    const Icon(Icons.star_rounded, size: 16, color: AppColors.warmAmber),
                                    const SizedBox(width: 3),
                                    Text(
                                      '${doc.rating}',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w800,
                                        color: AppColors.warmAmber,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),

                        const Divider(height: 20),

                        Row(
                          children: [
                            const Icon(Icons.event_available_rounded, size: 16, color: AppColors.mintGreen),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                doc.availableTime,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.mintGreen,
                                ),
                              ),
                            ),
                            Text(
                              'Fee: ${doc.consultationFee}',
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                                color: AppColors.navy,
                              ),
                            ),
                          ],
                        ),

                        const SizedBox(height: 12),

                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  side: const BorderSide(color: AppColors.primaryBlue),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                ),
                                onPressed: () {
                                  if (doc.phone.trim().isEmpty) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text('No direct phone listed. Tap Directions to visit this clinic.'),
                                        backgroundColor: AppColors.warmAmber,
                                      ),
                                    );
                                    return;
                                  }
                                  ExternalActionHelper.launchPhoneCall(
                                    context,
                                    doc.phone,
                                    contactName: doc.name,
                                  );
                                },
                                icon: const Icon(Icons.call_rounded, size: 18),
                                label: Text(doc.phone.trim().isNotEmpty ? 'Call' : 'No Phone'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  side: const BorderSide(color: AppColors.cyanAccent),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                ),
                                onPressed: () {
                                  ExternalActionHelper.launchMapsDirections(
                                    context,
                                    latitude: doc.latitude,
                                    longitude: doc.longitude,
                                    address: doc.hospital,
                                    label: doc.name,
                                  );
                                },
                                icon: const Icon(Icons.directions_rounded, size: 18),
                                label: const Text('Directions'),
                              ),
                            ),
                            if (doc.canBookInApp) ...[
                              const SizedBox(width: 8),
                              Expanded(
                                child: ElevatedButton.icon(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: AppColors.primaryBlue,
                                    foregroundColor: Colors.white,
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                  ),
                                  onPressed: () => _bookDoctor(context, doc),
                                  icon: const Icon(Icons.event_available_rounded, size: 18),
                                  label: const Text('Visit'),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  );
                }),

                if (_appointments.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  const Text(
                    'Scheduled Clinic & Home Visits',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.navy),
                  ),
                  const SizedBox(height: 10),
                  ..._appointments.map(
                    (a) => Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                      child: ListTile(
                        leading: const CircleAvatar(
                          backgroundColor: AppColors.primaryLight,
                          child: Icon(Icons.local_hospital_rounded, color: AppColors.primaryBlue),
                        ),
                        title: Text(
                          '${a['doctor_name'] ?? 'Doctor'} (${(a['appointment_type'] ?? 'clinic_visit').toString().replaceAll('_', ' ')})',
                          style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.navy),
                        ),
                        subtitle: Text(
                          'Status: ${(a['status'] ?? 'scheduled').toString().toUpperCase()} • ${a['scheduled_time'] ?? ''}',
                          style: const TextStyle(fontSize: 12.5),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),

          const Positioned(
            left: 18,
            bottom: 30,
            child: VoiceCommandButton(),
          ),
          // Floating Circular SOS
          Positioned(
            right: 20,
            bottom: 30,
            child: const CircularSOSButton(),
          ),
        ],
      ),
    );
  }
}

