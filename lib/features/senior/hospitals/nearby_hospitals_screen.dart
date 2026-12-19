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

class NearbyHospitalsScreen extends StatefulWidget {
  final ApiService? apiService;
  final Future<Position> Function()? locationProvider;
  final Future<bool> Function()? locationServiceEnabledCheck;
  final Future<LocationPermission> Function()? permissionCheck;
  final Future<LocationPermission> Function()? permissionRequest;

  const NearbyHospitalsScreen({
    super.key,
    this.apiService,
    this.locationProvider,
    this.locationServiceEnabledCheck,
    this.permissionCheck,
    this.permissionRequest,
  });

  @override
  State<NearbyHospitalsScreen> createState() => _NearbyHospitalsScreenState();
}

class _NearbyHospitalsScreenState extends State<NearbyHospitalsScreen> {
  late final ApiService _api;
  final TextEditingController _manualLocationCtrl = TextEditingController();

  List<HospitalModel> _hospitals = [];
  bool _isLoading = true;
  String? _errorMessage;
  String? _locationNotice;
  String? _activeProviderLabel;
  String? _resolvedLocationLabel;
  Position? _currentPosition;

  bool get _hasTestHooks =>
      widget.locationProvider != null ||
      widget.locationServiceEnabledCheck != null ||
      widget.permissionCheck != null ||
      widget.permissionRequest != null;

  @override
  void initState() {
    super.initState();
    _api = widget.apiService ?? ApiService();
    _discoverNearbyHospitals();
  }

  @override
  void dispose() {
    _manualLocationCtrl.dispose();
    super.dispose();
  }

  Future<void> _discoverNearbyHospitals() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _locationNotice = null;
    });

    final resolution = await LocationDiscoveryHelper.resolveLocation(
      api: _api,
      locationProvider: widget.locationProvider,
      locationServiceEnabledCheck: widget.locationServiceEnabledCheck,
      permissionCheck: widget.permissionCheck,
      permissionRequest: widget.permissionRequest,
      allowSavedFallback: true,
    );

    if (!resolution.hasUsableLocation) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _locationNotice = resolution.notice;
        });
      }
      return;
    }

    if (resolution.hasCoordinates) {
      _currentPosition = Position(
        longitude: resolution.longitude!,
        latitude: resolution.latitude!,
        timestamp: DateTime.now(),
        accuracy: 10,
        altitude: 0,
        altitudeAccuracy: 0,
        heading: 0,
        headingAccuracy: 0,
        speed: 0,
        speedAccuracy: 0,
      );
    }
    _locationNotice = resolution.notice;

    await _fetchHospitalsFromBackend(
      latitude: resolution.latitude,
      longitude: resolution.longitude,
      locationQuery: resolution.hasCoordinates ? null : resolution.locationQuery,
    );
  }

  Future<void> _searchManualLocation() async {
    final query = _manualLocationCtrl.text.trim();
    if (query.length < 2) {
      setState(() {
        _errorMessage = 'Please enter at least 2 characters for your city or locality.';
      });
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _currentPosition = null;
      _locationNotice = 'Showing hospitals near "$query"';
    });

    await _fetchHospitalsFromBackend(locationQuery: query, manualSearchQuery: query);
  }

  Future<void> _fetchHospitalsFromBackend({
    double? latitude,
    double? longitude,
    String? locationQuery,
    String? manualSearchQuery,
  }) async {
    try {
      final res = await _api.getNearbyHospitals(
        latitude: latitude,
        longitude: longitude,
        locationQuery: locationQuery,
        radiusKm: 10.0,
      );

      final rawList = (res['hospitals'] as List?) ?? const [];
      final parsed = rawList.whereType<Map<String, dynamic>>().map((h) {
        final distNum = h['distance_km'];
        final distLabel = distNum is num
            ? '${distNum.toStringAsFixed(1)} km away'
            : 'Distance unavailable';
        final phone = (h['phone'] ??
                h['helpline_phone'] ??
                h['ambulance_phone'] ??
                '')
            .toString()
            .trim();
        final verifiedEmergency = h['emergency_verified'] is bool
            ? h['emergency_verified'] as bool
            : null;

        return HospitalModel(
          id: h['id']?.toString() ?? h['name']?.toString() ?? 'hosp',
          name: h['name']?.toString() ?? 'Hospital',
          distance: distLabel,
          address: h['address']?.toString() ?? 'Address unavailable',
          emergencyPhone: phone,
          latitude: (h['latitude'] as num?)?.toDouble(),
          longitude: (h['longitude'] as num?)?.toDouble(),
          sourceProvider: h['source']?.toString() ?? res['provider']?.toString(),
          emergencyVerified: verifiedEmergency,
          hasIcu: h['has_icu'] == true,
          is24x7: verifiedEmergency == true,
          rating: 0.0,
        );
      }).toList();

      final queryCoords = res['query_coordinates'];
      final resolvedLat = (queryCoords is Map ? (queryCoords['latitude'] as num?)?.toDouble() : null) ?? latitude;
      final resolvedLng = (queryCoords is Map ? (queryCoords['longitude'] as num?)?.toDouble() : null) ?? longitude;
      final resolvedLabel = queryCoords is Map ? queryCoords['resolved_location']?.toString() : null;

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
        ));
      }

      if (mounted) {
        setState(() {
          _hospitals = parsed;
          _activeProviderLabel = res['provider']?.toString();
          _resolvedLocationLabel = resolvedLabel;
          if (_currentPosition == null && resolvedLat != null && resolvedLng != null) {
            _currentPosition = Position(
              longitude: resolvedLng,
              latitude: resolvedLat,
              timestamp: DateTime.now(),
              accuracy: 10,
              altitude: 0,
              altitudeAccuracy: 0,
              heading: 0,
              headingAccuracy: 0,
              speed: 0,
              speedAccuracy: 0,
            );
          }
          _isLoading = false;
          _errorMessage = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _hospitals = [];
          _isLoading = false;
          _errorMessage = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  void _callHospital(BuildContext context, HospitalModel hosp) {
    if (hosp.emergencyPhone.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No direct hospital phone listed. Use SOS 112 for urgent dispatch.'),
          backgroundColor: AppColors.warmAmber,
        ),
      );
      return;
    }

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Row(
          children: [
            Icon(Icons.emergency_rounded, color: AppColors.coralRed),
            SizedBox(width: 10),
            Expanded(
              child: Text('Hospital Desk Call', style: AppTextStyles.titleMedium),
            ),
          ],
        ),
        content: Text(
          'Open your phone dialer for ${hosp.name} at ${hosp.emergencyPhone}?',
          style: AppTextStyles.bodyMedium,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.coralRed),
            onPressed: () async {
              Navigator.pop(ctx);
              await ExternalActionHelper.launchPhoneCall(
                context,
                hosp.emergencyPhone,
                contactName: hosp.name,
              );
            },
            child: const Text('Call Now'),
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
        title: const Text('Nearby Hospitals', style: AppTextStyles.titleLarge),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded),
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          IconButton(
            tooltip: 'Use Current GPS',
            icon: const Icon(Icons.my_location_rounded, color: AppColors.primaryBlue),
            onPressed: _discoverNearbyHospitals,
          ),
        ],
      ),
      body: Stack(
        children: [
          SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 110),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppColors.cyanBg,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: AppColors.cyanAccent.withAlpha(40)),
                  ),
                  child: Row(
                    children: [
                      const CircleAvatar(
                        backgroundColor: AppColors.cyanAccent,
                        child: Icon(Icons.local_hospital_rounded, color: Colors.white),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Location-Aware Hospital Finder',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                                color: AppColors.navy,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              _currentPosition != null
                                  ? '${_resolvedLocationLabel != null && _resolvedLocationLabel!.isNotEmpty ? '$_resolvedLocationLabel • ' : ''}'
                                      'GPS: ${_currentPosition!.latitude.toStringAsFixed(4)}, ${_currentPosition!.longitude.toStringAsFixed(4)}'
                                      '${_activeProviderLabel != null ? ' • Source: $_activeProviderLabel' : ''}'
                                  : (_locationNotice ?? 'Acquiring location or enter a city/area below.'),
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
                          hintText: 'Enter city or locality (e.g. Jaipur, Bandra)',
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
                        const Icon(Icons.location_off_rounded, color: AppColors.warmAmber),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _locationNotice!,
                            style: const TextStyle(fontSize: 12.5, color: AppColors.navy, fontWeight: FontWeight.w600),
                          ),
                        ),
                        TextButton(
                          onPressed: _discoverNearbyHospitals,
                          child: const Text('Retry GPS'),
                        ),
                      ],
                    ),
                  ),
                ],

                const SizedBox(height: 18),

                const Text(
                  'Nearby Hospitals (Sorted by Distance)',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: AppColors.navy,
                  ),
                ),
                const SizedBox(height: 12),

                if (_isLoading)
                  const Center(
                    child: Padding(
                      padding: EdgeInsets.all(32),
                      child: CircularProgressIndicator(),
                    ),
                  )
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
                          onPressed: _discoverNearbyHospitals,
                          icon: const Icon(Icons.refresh_rounded),
                          label: const Text('Retry'),
                        ),
                      ],
                    ),
                  )
                else if (_hospitals.isEmpty)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: AppColors.cardBorder),
                    ),
                    child: const Text(
                      'No hospitals found for this area. Try searching a nearby city or increasing radius.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppColors.textSecondary, fontWeight: FontWeight.w600),
                    ),
                  )
                else
                  ..._hospitals.map((hosp) {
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
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: AppColors.primaryLight,
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: const Icon(
                                  Icons.local_hospital_rounded,
                                  color: AppColors.primaryBlue,
                                  size: 28,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      hosp.name,
                                      style: const TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w800,
                                        color: AppColors.navy,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      hosp.address,
                                      style: AppTextStyles.bodySmall,
                                    ),
                                    if (hosp.emergencyPhone.isNotEmpty) ...[
                                      const SizedBox(height: 4),
                                      Text(
                                        'Phone: ${hosp.emergencyPhone}',
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.primaryBlue,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ],
                          ),

                          const SizedBox(height: 12),

                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: AppColors.primaryLight,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(Icons.near_me_rounded, size: 13, color: AppColors.primaryBlue),
                                    const SizedBox(width: 4),
                                    Text(
                                      hosp.distance,
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: AppColors.primaryBlue,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (hosp.emergencyVerified == true)
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: AppColors.mintBg,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: const Text(
                                    'Emergency Verified',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                      color: AppColors.mintGreen,
                                    ),
                                  ),
                                ),
                              if (hosp.sourceProvider != null && hosp.sourceProvider!.isNotEmpty)
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: AppColors.background,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(color: AppColors.cardBorder),
                                  ),
                                  child: Text(
                                    hosp.sourceProvider!,
                                    style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ),
                            ],
                          ),

                          const Divider(height: 20),

                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton.icon(
                                  style: OutlinedButton.styleFrom(
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                  ),
                                  onPressed: () {
                                    ExternalActionHelper.launchMapsDirections(
                                      context,
                                      latitude: hosp.latitude,
                                      longitude: hosp.longitude,
                                      address: hosp.address,
                                      label: hosp.name,
                                    );
                                  },
                                  icon: const Icon(Icons.directions_rounded, size: 18),
                                  label: const Text('Directions'),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: ElevatedButton.icon(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: hosp.emergencyPhone.isNotEmpty
                                        ? AppColors.coralRed
                                        : Colors.grey.shade400,
                                    foregroundColor: Colors.white,
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                  ),
                                  onPressed: hosp.emergencyPhone.isNotEmpty
                                      ? () => _callHospital(context, hosp)
                                      : null,
                                  icon: const Icon(Icons.phone_rounded, size: 18),
                                  label: Text(
                                    hosp.emergencyPhone.isNotEmpty ? 'Call Hospital' : 'No Phone',
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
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
