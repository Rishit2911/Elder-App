import 'package:flutter/material.dart';
import 'file_viewer_stub.dart'
    if (dart.library.html) 'file_viewer_web.dart' as viewer;

Future<void> openDocumentFile(
  String url, {
  String? filename,
  BuildContext? context,
}) {
  return viewer.openDocumentUrl(url, filename: filename, context: context);
}
