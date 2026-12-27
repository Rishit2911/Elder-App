import 'dart:async';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

/// Production-ready Camera helper for Android and iOS devices
class WebCameraHelper {
  CameraController? _controller;
  List<CameraDescription> _cameras = [];
  bool isInitialized = false;
  String? lastErrorReason;

  Future<bool> initializeCamera() async {
    try {
      _cameras = await availableCameras();
      if (_cameras.isEmpty) {
        lastErrorReason = 'No camera hardware detected on this device.';
        debugPrint('No physical cameras found on this mobile device.');
        return false;
      }

      // Prioritize front-facing selfie camera for biometric facial verification
      final frontCamera = _cameras.firstWhere(
        (cam) => cam.lensDirection == CameraLensDirection.front,
        orElse: () => _cameras.first,
      );

      _controller = CameraController(
        frontCamera,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.jpeg,
      );

      await _controller!.initialize();
      isInitialized = true;
      return true;
    } catch (e) {
      lastErrorReason = 'Camera access denied or unavailable. Tap Verify to retry or sign in with password.';
      debugPrint('Mobile camera initialization error: $e');
      isInitialized = false;
      return false;
    }
  }

  Future<List<int>?> captureSelfieFallback() async {
    try {
      final picker = ImagePicker();
      final photo = await picker.pickImage(
        source: ImageSource.camera,
        preferredCameraDevice: CameraDevice.front,
        imageQuality: 90,
      );
      if (photo == null) return null;
      return await photo.readAsBytes();
    } catch (e) {
      debugPrint('Mobile selfie fallback error: $e');
      return null;
    }
  }

  Future<List<int>?> captureSnapshot() async {
    if (_controller == null || !_controller!.value.isInitialized) {
      return null;
    }
    try {
      final xFile = await _controller!.takePicture();
      final bytes = await xFile.readAsBytes();
      return bytes;
    } catch (e) {
      debugPrint('Mobile camera snapshot error: $e');
      return null;
    }
  }

  Widget buildPreview() {
    if (!isInitialized || _controller == null || !_controller!.value.isInitialized) {
      return const SizedBox.shrink();
    }

    return Transform.scale(
      scaleX: -1,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(130),
        child: ColoredBox(
          color: Colors.black,
          child: Center(
            child: AspectRatio(
              aspectRatio: 260 / 330,
              child: CameraPreview(_controller!),
            ),
          ),
        ),
      ),
    );
  }

  void dispose() {
    try {
      _controller?.dispose();
    } catch (_) {}
    _controller = null;
    isInitialized = false;
  }
}

