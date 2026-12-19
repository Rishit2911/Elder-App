import 'package:flutter/material.dart';
// ignore: avoid_web_libraries_in_flutter
import 'dart:html' as html;

Future<void> openDocumentUrl(
  String url, {
  String? filename,
  BuildContext? context,
}) async {
  final anchor = html.AnchorElement(href: url)..target = '_blank';
  if (filename != null && filename.isNotEmpty) {
    anchor.download = filename;
  }
  anchor.click();
}
