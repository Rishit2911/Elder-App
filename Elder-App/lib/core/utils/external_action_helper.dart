import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

typedef UriLauncherCallback = Future<bool> Function(Uri uri);

class ExternalActionHelper {
  static UriLauncherCallback? _launcherOverride;
  static UriLauncherCallback? _canLaunchOverride;

  /// Test hook to intercept external URI launches cleanly in widget/unit tests.
  static void setTestOverrides({
    UriLauncherCallback? launcher,
    UriLauncherCallback? canLaunch,
  }) {
    _launcherOverride = launcher;
    _canLaunchOverride = canLaunch;
  }

  static void resetTestOverrides() {
    _launcherOverride = null;
    _canLaunchOverride = null;
  }

  /// Normalizes and validates dialable phone numbers (supports +country codes and
  /// Indian short emergency codes like 100, 102, 108, 112, 1050, 14567).
  /// Returns null when the input is missing or not a dialable phone number.
  static String? normalizePhoneNumber(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty ||
        trimmed == '--' ||
        trimmed.toLowerCase() == 'n/a' ||
        trimmed.toLowerCase().contains('not provided')) {
      return null;
    }

    final hasPlus = trimmed.startsWith('+');
    final digitsOnly = trimmed.replaceAll(RegExp(r'[^0-9]'), '');
    if (digitsOnly.isEmpty) return null;

    const shortEmergencyCodes = {
      '100',
      '101',
      '102',
      '104',
      '108',
      '112',
      '1050',
      '1091',
      '14567',
    };
    if (!hasPlus && shortEmergencyCodes.contains(digitsOnly)) {
      return digitsOnly;
    }
    if (digitsOnly.length < 7 || digitsOnly.length > 15) {
      return null;
    }
    return hasPlus ? '+$digitsOnly' : digitsOnly;
  }

  static Uri? buildPhoneUri(String? phone) {
    final normalized = normalizePhoneNumber(phone);
    if (normalized == null) return null;
    return Uri(scheme: 'tel', path: normalized);
  }

  static Uri? buildSmsUri(String? phone, {String? body}) {
    final normalized = normalizePhoneNumber(phone);
    if (normalized == null) return null;
    final cleanBody = body?.trim();
    return Uri(
      scheme: 'sms',
      path: normalized,
      queryParameters:
          (cleanBody != null && cleanBody.isNotEmpty) ? {'body': cleanBody} : null,
    );
  }

  static Uri? buildMapsUri({
    double? latitude,
    double? longitude,
    String? address,
    String? label,
  }) {
    final hasValidCoords = latitude != null &&
        longitude != null &&
        latitude.isFinite &&
        longitude.isFinite &&
        latitude >= -90 &&
        latitude <= 90 &&
        longitude >= -180 &&
        longitude <= 180;

    if (hasValidCoords) {
      return Uri.https(
        'www.google.com',
        '/maps/search/',
        {
          'api': '1',
          'query': '${latitude.toStringAsFixed(6)},${longitude.toStringAsFixed(6)}',
        },
      );
    }

    final parts = <String>[
      if (label != null && label.trim().isNotEmpty) label.trim(),
      if (address != null && address.trim().isNotEmpty && address.trim() != '--')
        address.trim(),
    ];
    if (parts.isEmpty) return null;

    return Uri.https(
      'www.google.com',
      '/maps/search/',
      {
        'api': '1',
        'query': parts.join(', '),
      },
    );
  }

  static Future<bool> _launch(Uri uri) async {
    if (_canLaunchOverride != null) {
      final allowed = await _canLaunchOverride!(uri);
      if (!allowed) return false;
    } else if (_launcherOverride == null) {
      final supported = await canLaunchUrl(uri);
      if (!supported) {
        return false;
      }
    }

    if (_launcherOverride != null) {
      return await _launcherOverride!(uri);
    }
    return await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  static void _showError(BuildContext context, String message) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: const Color(0xFFE53935),
      ),
    );
  }

  static Future<bool> launchPhoneCall(
    BuildContext context,
    String? phone, {
    String? contactName,
  }) async {
    final uri = buildPhoneUri(phone);
    if (uri == null) {
      final who = (contactName != null && contactName.isNotEmpty)
          ? contactName
          : 'this contact';
      _showError(context, 'No valid phone number available for $who.');
      return false;
    }

    try {
      final ok = await _launch(uri);
      if (!ok) {
        _showError(context, 'Could not open phone dialer for ${uri.path}.');
      }
      return ok;
    } catch (e) {
      _showError(context, 'Unable to place call: $e');
      return false;
    }
  }

  static Future<bool> launchSmsMessage(
    BuildContext context,
    String? phone, {
    String? recipientName,
    String? body,
  }) async {
    final uri = buildSmsUri(phone, body: body);
    if (uri == null) {
      final who = (recipientName != null && recipientName.isNotEmpty)
          ? recipientName
          : 'this contact';
      _showError(context, 'No valid phone number available to message $who.');
      return false;
    }

    try {
      final ok = await _launch(uri);
      if (!ok) {
        _showError(context, 'Could not open SMS app for ${uri.path}.');
      }
      return ok;
    } catch (e) {
      _showError(context, 'Unable to open messaging app: $e');
      return false;
    }
  }

  static Future<bool> launchMapsDirections(
    BuildContext context, {
    double? latitude,
    double? longitude,
    String? address,
    String? label,
  }) async {
    final uri = buildMapsUri(
      latitude: latitude,
      longitude: longitude,
      address: address,
      label: label,
    );
    if (uri == null) {
      _showError(context, 'Location coordinates or address unavailable for directions.');
      return false;
    }

    try {
      final ok = await _launch(uri);
      if (!ok) {
        _showError(context, 'No maps application available to open directions.');
      }
      return ok;
    } catch (e) {
      _showError(context, 'Unable to open maps: $e');
      return false;
    }
  }
}
