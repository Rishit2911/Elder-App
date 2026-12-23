import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

import '../../data/services/auth_api_service.dart';

typedef AuthenticatedGetFn = Future<http.Response> Function(
  Uri uri,
  Map<String, String> extraHeaders,
);
typedef TempDirProviderFn = Future<Directory> Function();
typedef NativeFileOpenerFn = Future<OpenResult> Function(
  String filePath, {
  String? mimeType,
});

class MobileFileDownloadException implements Exception {
  final String message;
  const MobileFileDownloadException(this.message);

  @override
  String toString() => message;
}

class MobileDocumentViewer {
  static const Map<String, String> _mimeToExtension = {
    'application/pdf': '.pdf',
    'image/jpeg': '.jpg',
    'image/jpg': '.jpg',
    'image/png': '.png',
    'image/webp': '.webp',
    'text/plain': '.txt',
  };

  static const Set<String> _allowedExtensions = {
    '.pdf',
    '.jpg',
    '.jpeg',
    '.png',
    '.webp',
    '.txt',
  };

  static AuthenticatedGetFn? _authenticatedGetOverride;
  static TempDirProviderFn? _tempDirOverride;
  static NativeFileOpenerFn? _fileOpenerOverride;

  /// Test hooks for verifying download auth, MIME validation, path-traversal
  /// sanitization, and native opener behavior offline.
  static void setTestOverrides({
    AuthenticatedGetFn? authenticatedGet,
    TempDirProviderFn? tempDirProvider,
    NativeFileOpenerFn? fileOpener,
  }) {
    _authenticatedGetOverride = authenticatedGet;
    _tempDirOverride = tempDirProvider;
    _fileOpenerOverride = fileOpener;
  }

  static void resetTestOverrides() {
    _authenticatedGetOverride = null;
    _tempDirOverride = null;
    _fileOpenerOverride = null;
  }

  static Uri stripTokenQueryParam(Uri uri) {
    if (!uri.queryParameters.containsKey('token')) return uri;
    final filtered = Map<String, String>.from(uri.queryParameters)..remove('token');
    if (filtered.isEmpty) {
      return Uri(
        scheme: uri.scheme,
        userInfo: uri.userInfo,
        host: uri.host,
        port: uri.hasPort ? uri.port : null,
        path: uri.path,
        fragment: uri.hasFragment ? uri.fragment : null,
      );
    }
    return uri.replace(queryParameters: filtered);
  }

  static String? validateAndResolveMimeType({
    required String? contentTypeHeader,
    required List<int> bytes,
    String? filename,
  }) {
    final normalizedHeader = (contentTypeHeader ?? '')
        .split(';')
        .first
        .trim()
        .toLowerCase();

    if (normalizedHeader.isNotEmpty &&
        normalizedHeader != 'application/octet-stream') {
      if (_mimeToExtension.containsKey(normalizedHeader)) {
        return normalizedHeader == 'image/jpg' ? 'image/jpeg' : normalizedHeader;
      }
      return null;
    }

    // Magic-bytes detection for octet-stream or missing headers
    if (bytes.length >= 4 &&
        bytes[0] == 0x25 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x44 &&
        bytes[3] == 0x46) {
      return 'application/pdf';
    }
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return 'image/jpeg';
    }
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return 'image/png';
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return 'image/webp';
    }

    final lowerName = (filename ?? '').toLowerCase();
    if (lowerName.endsWith('.txt')) return 'text/plain';
    return null;
  }

  static String sanitizeSafeFilename({
    required String? requestedFilename,
    required String? contentDispositionHeader,
    required String mimeType,
  }) {
    String candidate = '';
    if (contentDispositionHeader != null && contentDispositionHeader.isNotEmpty) {
      final match = RegExp(r'filename="?([^";]+)"?', caseSensitive: false)
          .firstMatch(contentDispositionHeader);
      if (match != null && match.group(1) != null) {
        candidate = match.group(1)!.trim();
      }
    }
    if (candidate.isEmpty && requestedFilename != null) {
      candidate = requestedFilename.trim();
    }

    // Drop any path segments or traversal tokens
    candidate = candidate.replaceAll('\\', '/').split('/').last;
    candidate = candidate.replaceAll('..', '');
    candidate = candidate.replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_');
    candidate = candidate.replaceAll(RegExp(r'^[._-]+|[._-]+$'), '');

    final expectedExt = _mimeToExtension[mimeType] ?? '.pdf';
    String stem = candidate;
    final dotIdx = candidate.lastIndexOf('.');
    if (dotIdx > 0) {
      final currentExt = candidate.substring(dotIdx).toLowerCase();
      if (_allowedExtensions.contains(currentExt)) {
        stem = candidate.substring(0, dotIdx);
      }
    }
    if (stem.isEmpty) {
      stem = 'medical_document';
    }
    if (stem.length > 60) {
      stem = stem.substring(0, 60);
    }

    final ts = DateTime.now().millisecondsSinceEpoch;
    return '${stem}_$ts$expectedExt';
  }

  static Future<void> _cleanupExpiredCacheFiles(Directory cacheDir) async {
    try {
      if (!await cacheDir.exists()) return;
      final cutoff = DateTime.now().subtract(const Duration(hours: 24));
      await for (final entity in cacheDir.list()) {
        if (entity is File) {
          final stat = await entity.stat();
          if (stat.modified.isBefore(cutoff)) {
            await entity.delete();
          }
        }
      }
    } catch (_) {}
  }

  static String _extractHttpError(http.Response res) {
    if (res.statusCode == 401) {
      return 'Session expired or unauthorized. Please sign in again.';
    }
    if (res.statusCode == 403) {
      return 'Access restricted: You are not authorized to view this document.';
    }
    try {
      final decoded = jsonDecode(utf8.decode(res.bodyBytes));
      if (decoded is Map<String, dynamic>) {
        final detail = decoded['detail'] ?? decoded['message'];
        if (detail != null && detail.toString().isNotEmpty) {
          return detail.toString();
        }
      }
    } catch (_) {}
    return 'Failed to download document (HTTP ${res.statusCode}).';
  }

  static Future<String> downloadAndOpen({
    required String url,
    String? filename,
    BuildContext? context,
  }) async {
    if (url.trim().isEmpty) {
      throw const MobileFileDownloadException('Invalid document URL.');
    }

    final parsedUri = Uri.tryParse(url.trim());
    if (parsedUri == null || !parsedUri.hasScheme) {
      throw const MobileFileDownloadException('Invalid document download link.');
    }

    final cleanUri = stripTokenQueryParam(parsedUri);
    final embeddedToken = parsedUri.queryParameters['token'];

    ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? loadingBanner;
    if (context != null && context.mounted) {
      loadingBanner = ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Row(
            children: [
              SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white,
                ),
              ),
              SizedBox(width: 12),
              Text('Downloading secure medical file...'),
            ],
          ),
          duration: Duration(seconds: 20),
        ),
      );
    }

    try {
      http.Response res;
      if (_authenticatedGetOverride != null) {
        res = await _authenticatedGetOverride!(cleanUri, const {});
      } else {
        final client = http.Client();
        try {
          res = await AuthApiService().sendAuthenticatedRequest((headers) {
            final reqHeaders = Map<String, String>.from(headers);
            if ((!reqHeaders.containsKey('Authorization') ||
                    reqHeaders['Authorization'] == 'Bearer null') &&
                embeddedToken != null &&
                embeddedToken.isNotEmpty) {
              reqHeaders['Authorization'] = 'Bearer $embeddedToken';
            }
            return client
                .get(cleanUri, headers: reqHeaders)
                .timeout(const Duration(seconds: 25));
          });
        } finally {
          client.close();
        }
      }

      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw MobileFileDownloadException(_extractHttpError(res));
      }
      if (res.bodyBytes.isEmpty) {
        throw const MobileFileDownloadException(
          'Downloaded document file is empty.',
        );
      }

      final mimeType = validateAndResolveMimeType(
        contentTypeHeader: res.headers['content-type'],
        bytes: res.bodyBytes,
        filename: filename,
      );
      if (mimeType == null) {
        throw const MobileFileDownloadException(
          'Unsupported or unsafe file format.',
        );
      }

      final safeName = sanitizeSafeFilename(
        requestedFilename: filename,
        contentDispositionHeader: res.headers['content-disposition'],
        mimeType: mimeType,
      );

      final rootTemp = _tempDirOverride != null
          ? await _tempDirOverride!()
          : await getTemporaryDirectory();
      final privateDocsDir = Directory('${rootTemp.path}${Platform.pathSeparator}elderly_seva_private_docs');
      if (!await privateDocsDir.exists()) {
        await privateDocsDir.create(recursive: true);
      }
      await _cleanupExpiredCacheFiles(privateDocsDir);

      final targetFile = File(
        '${privateDocsDir.path}${Platform.pathSeparator}$safeName',
      );
      await targetFile.writeAsBytes(res.bodyBytes, flush: true);

      final OpenResult openResult;
      if (_fileOpenerOverride != null) {
        openResult = await _fileOpenerOverride!(targetFile.path, mimeType: mimeType);
      } else {
        openResult = await OpenFilex.open(targetFile.path, type: mimeType);
      }

      loadingBanner?.close();

      if (openResult.type != ResultType.done) {
        final msg = openResult.message.isNotEmpty
            ? openResult.message
            : 'No application available on device to open $mimeType files.';
        throw MobileFileDownloadException(msg);
      }

      return targetFile.path;
    } on SessionExpiredException {
      loadingBanner?.close();
      const msg = 'Session expired. Please sign in again to view documents.';
      if (context != null && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text(msg), backgroundColor: Color(0xFFE53935)),
        );
      }
      throw const MobileFileDownloadException(msg);
    } on MobileFileDownloadException catch (e) {
      loadingBanner?.close();
      if (context != null && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.message),
            backgroundColor: const Color(0xFFE53935),
          ),
        );
      }
      rethrow;
    } catch (e) {
      loadingBanner?.close();
      final msg = 'Could not open document: $e';
      if (context != null && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(msg), backgroundColor: const Color(0xFFE53935)),
        );
      }
      throw MobileFileDownloadException(msg);
    }
  }
}

Future<void> openDocumentUrl(
  String url, {
  String? filename,
  BuildContext? context,
}) async {
  try {
    await MobileDocumentViewer.downloadAndOpen(
      url: url,
      filename: filename,
      context: context,
    );
  } catch (_) {
    // User-facing feedback already displayed on context when mounted.
  }
}
