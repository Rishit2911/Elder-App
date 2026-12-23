import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../data/services/api_service.dart';

class LocationResolutionResult {
  final double? latitude;
  final double? longitude;
  final String? locationQuery;
  final String? resolvedLabel;
  final bool isLiveGps;
  final bool isSavedFallback;
  final String? notice;

  const LocationResolutionResult({
    this.latitude,
    this.longitude,
    this.locationQuery,
    this.resolvedLabel,
    this.isLiveGps = false,
    this.isSavedFallback = false,
    this.notice,
  });

  bool get hasCoordinates => latitude != null && longitude != null;
  bool get hasQuery => locationQuery != null && locationQuery!.trim().isNotEmpty;
  bool get hasUsableLocation => hasCoordinates || hasQuery;
}

class LocationDiscoveryHelper {
  static const String _kLatKey = 'elder_seva_saved_lat';
  static const String _kLngKey = 'elder_seva_saved_lng';
  static const String _kQueryKey = 'elder_seva_saved_loc_query';
  static const String _kLabelKey = 'elder_seva_saved_loc_label';

  static bool get isInsecureWebOrigin {
    if (!kIsWeb) return false;
    final host = Uri.base.host.toLowerCase();
    return Uri.base.scheme == 'http' && host != 'localhost' && host != '127.0.0.1';
  }

  static Future<void> saveLocalLocation({
    double? latitude,
    double? longitude,
    String? locationQuery,
    String? resolvedLabel,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (latitude != null && longitude != null) {
        await prefs.setDouble(_kLatKey, latitude);
        await prefs.setDouble(_kLngKey, longitude);
      }
      if (locationQuery != null && locationQuery.trim().isNotEmpty) {
        await prefs.setString(_kQueryKey, locationQuery.trim());
      }
      if (resolvedLabel != null && resolvedLabel.trim().isNotEmpty) {
        await prefs.setString(_kLabelKey, resolvedLabel.trim());
      }
    } catch (_) {}
  }

  static Future<LocationResolutionResult?> getLocalSavedLocation() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final lat = prefs.getDouble(_kLatKey);
      final lng = prefs.getDouble(_kLngKey);
      final q = prefs.getString(_kQueryKey);
      final label = prefs.getString(_kLabelKey);
      if ((lat != null && lng != null) || (q != null && q.isNotEmpty)) {
        return LocationResolutionResult(
          latitude: lat,
          longitude: lng,
          locationQuery: q,
          resolvedLabel: label,
          isSavedFallback: true,
        );
      }
    } catch (_) {}
    return null;
  }

  static Future<LocationResolutionResult> resolveLocation({
    required ApiService api,
    Future<Position> Function()? locationProvider,
    Future<bool> Function()? locationServiceEnabledCheck,
    Future<LocationPermission> Function()? permissionCheck,
    Future<LocationPermission> Function()? permissionRequest,
    bool allowSavedFallback = true,
  }) async {
    final hasTestHooks = locationProvider != null ||
        locationServiceEnabledCheck != null ||
        permissionCheck != null ||
        permissionRequest != null;

    String? failureNotice;

    try {
      Position? pos;
      if (locationProvider != null) {
        pos = await locationProvider();
      } else {
        final serviceEnabled = locationServiceEnabledCheck != null
            ? await locationServiceEnabledCheck()
            : await Geolocator.isLocationServiceEnabled();
        if (!serviceEnabled) {
          failureNotice = isInsecureWebOrigin
              ? 'Browser GPS is blocked on HTTP (${Uri.base.host}). Enter your area/city/pincode below once, or open over HTTPS / mobile app for automatic GPS.'
              : 'Device GPS is disabled. Enable Location Services or enter your city/area below.';
        } else {
          var permission = permissionCheck != null
              ? await permissionCheck()
              : await Geolocator.checkPermission();
          if (permission == LocationPermission.denied) {
            permission = permissionRequest != null
                ? await permissionRequest()
                : await Geolocator.requestPermission();
          }
          if (permission == LocationPermission.denied ||
              permission == LocationPermission.deniedForever) {
            failureNotice = permission == LocationPermission.deniedForever
                ? 'Location permission is permanently denied. Enable it in settings or search a city/area below.'
                : 'Location permission denied. Grant GPS access or enter your city/area below.';
          } else {
            pos = await Geolocator.getCurrentPosition(
              locationSettings: const LocationSettings(
                accuracy: LocationAccuracy.high,
              ),
            ).timeout(const Duration(seconds: 10));
          }
        }
      }

      if (pos != null) {
        if (!hasTestHooks) {
          unawaited(saveLocalLocation(latitude: pos.latitude, longitude: pos.longitude));
          unawaited(api.saveUserLocation(latitude: pos.latitude, longitude: pos.longitude));
        }
        return LocationResolutionResult(
          latitude: pos.latitude,
          longitude: pos.longitude,
          isLiveGps: true,
        );
      }
    } catch (e) {
      if (!kIsWeb && !hasTestHooks) {
        try {
          final lastKnown = await Geolocator.getLastKnownPosition();
          if (lastKnown != null) {
            unawaited(saveLocalLocation(latitude: lastKnown.latitude, longitude: lastKnown.longitude));
            return LocationResolutionResult(
              latitude: lastKnown.latitude,
              longitude: lastKnown.longitude,
              isLiveGps: true,
              notice: 'Using last known GPS coordinates.',
            );
          }
        } catch (_) {}
      }

      final raw = e.toString().toLowerCase();
      if (isInsecureWebOrigin || raw.contains('secure origin') || raw.contains('only secure origins')) {
        failureNotice =
            'Mobile browser blocked automatic GPS on HTTP (${Uri.base.host}). Enter your area/city/pincode below (saved for all screens), or use the mobile app / HTTPS.';
      } else {
        failureNotice = 'Could not read GPS location automatically. Enter your city, locality, or pincode below.';
      }
    }

    if (allowSavedFallback && !hasTestHooks) {
      final localSaved = await getLocalSavedLocation();
      if (localSaved != null && localSaved.hasUsableLocation) {
        final label = localSaved.resolvedLabel ?? localSaved.locationQuery ?? 'Saved GPS Location';
        return LocationResolutionResult(
          latitude: localSaved.latitude,
          longitude: localSaved.longitude,
          locationQuery: localSaved.locationQuery,
          resolvedLabel: localSaved.resolvedLabel,
          isSavedFallback: true,
          notice: '$failureNotice Showing saved location ($label).',
        );
      }

      try {
        final remoteLoc = await api.getSavedLocation();
        if (remoteLoc['has_saved_location'] == true) {
          final lat = (remoteLoc['latitude'] as num?)?.toDouble();
          final lng = (remoteLoc['longitude'] as num?)?.toDouble();
          final city = remoteLoc['city']?.toString();
          final postal = remoteLoc['postal_code']?.toString();
          final q = (city != null && postal != null)
              ? '$city, $postal'
              : (city ?? postal);
          if ((lat != null && lng != null) || (q != null && q.isNotEmpty)) {
            unawaited(saveLocalLocation(
              latitude: lat,
              longitude: lng,
              locationQuery: q,
              resolvedLabel: q,
            ));
            return LocationResolutionResult(
              latitude: lat,
              longitude: lng,
              locationQuery: q,
              resolvedLabel: q,
              isSavedFallback: true,
              notice: '$failureNotice Showing saved location${q != null ? ' ($q)' : ''}.',
            );
          }
        }
      } catch (_) {}
    }

    return LocationResolutionResult(
      notice: failureNotice ?? 'Enter your city or locality below to find nearby results.',
    );
  }
}
