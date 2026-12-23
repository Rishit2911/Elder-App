import 'package:flutter/material.dart';

class WebCameraHelper {
  final String viewType = 'stub';
  bool isInitialized = false;
  String? lastErrorReason;

  Future<bool> initializeCamera() async => false;

  Future<List<int>?> captureSnapshot() async => null;

  Future<List<int>?> captureSelfieFallback() async => null;

  Widget buildPreview() => const SizedBox.shrink();

  void dispose() {}
}
