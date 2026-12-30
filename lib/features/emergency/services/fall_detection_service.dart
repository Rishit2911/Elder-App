import 'dart:async';
import 'dart:math' as math;
import 'package:sensors_plus/sensors_plus.dart';

class FallDetectionService {
  final void Function(FallEvent) onFallDetected;
  final void Function()? onFallResolved;

  /// Shared guard so nested screens (Dashboard + SOS screen) do not display
  /// overlapping fall overlays simultaneously.
  static bool isAnyFallOverlayActive = false;

  StreamSubscription<AccelerometerEvent>? _accelerometerSubscription;
  StreamSubscription<GyroscopeEvent>? _gyroscopeSubscription;
  Timer? _confirmTimer;

  static const double _impactThreshold = 19.5;
  static const double _moderateImpactThreshold = 15.0;
  static const double _freeFallThreshold = 4.5;
  static const double _suddenJumpThreshold = 8.5;
  static const double _gyroscopeThreshold = 2.2;
  static const int _cooldownTimeMs = 10000;

  bool _isFallDetectionActive = false;
  bool _isInFallState = false;
  DateTime? _lastFallTime;
  DateTime? _lastFreeFallTime;

  double _lastAccelMag = 9.81;
  double _lastGyroMag = 0.0;
  final List<double> _magnitudeWindow = [];
  static const int _windowSize = 6;

  FallDetectionService({
    required this.onFallDetected,
    this.onFallResolved,
  });

  bool get isFallDetectionActive => _isFallDetectionActive;
  bool get isInFallState => _isInFallState;

  void startFallDetection() {
    if (_isFallDetectionActive) return;

    _isFallDetectionActive = true;
    _isInFallState = false;
    _magnitudeWindow.clear();

    runZonedGuarded(() {
      _accelerometerSubscription = accelerometerEventStream().listen(
        (event) => processAccelerometerSample(event.x, event.y, event.z),
        onError: (_) {},
        cancelOnError: false,
      );
    }, (_, __) {});

    runZonedGuarded(() {
      _gyroscopeSubscription = gyroscopeEventStream().listen(
        (event) => processGyroscopeSample(event.x, event.y, event.z),
        onError: (_) {},
        cancelOnError: false,
      );
    }, (_, __) {});
  }

  void stopFallDetection() {
    _confirmTimer?.cancel();
    _confirmTimer = null;
    _accelerometerSubscription?.cancel();
    _gyroscopeSubscription?.cancel();
    _accelerometerSubscription = null;
    _gyroscopeSubscription = null;
    _isFallDetectionActive = false;
    if (_isInFallState) {
      isAnyFallOverlayActive = false;
    }
    _isInFallState = false;
    _magnitudeWindow.clear();
  }

  /// Processes a single gyroscope sample (rad/s). Exposed for unit tests.
  void processGyroscopeSample(double gx, double gy, double gz) {
    if (!_isFallDetectionActive || _isInFallState) return;
    _lastGyroMag = math.sqrt(gx * gx + gy * gy + gz * gz);
  }

  /// Processes a single accelerometer sample (m/s^2). Exposed for unit tests.
  void processAccelerometerSample(
    double ax,
    double ay,
    double az, {
    DateTime? timestamp,
    bool immediateConfirm = false,
  }) {
    if (!_isFallDetectionActive || _isInFallState) return;

    final now = timestamp ?? DateTime.now();
    final mag = math.sqrt(ax * ax + ay * ay + az * az);
    _lastAccelMag = mag;

    if (mag < _freeFallThreshold) {
      _lastFreeFallTime = now;
    }

    _magnitudeWindow.add(mag);
    if (_magnitudeWindow.length > _windowSize) {
      _magnitudeWindow.removeAt(0);
    }

    if (_detectFallPattern(now)) {
      _triggerFallDetection(now, immediateConfirm: immediateConfirm);
    }
  }

  /// Safely triggers the potential-fall confirmation flow for live client demos.
  void simulateFallAlert() {
    if (_isInFallState || isAnyFallOverlayActive) return;
    _isInFallState = true;
    isAnyFallOverlayActive = true;
    _lastFallTime = DateTime.now();
    onFallDetected(
      FallEvent(
        status: FallStatus.potential,
        timestamp: _lastFallTime!,
        confidence: 0.95,
        details: FallDetails(
          accelerationMagnitude: 22.0,
          gyroscopeMagnitude: 3.5,
        ),
      ),
    );
  }

  bool _detectFallPattern(DateTime now) {
    if (_magnitudeWindow.length < 3) return false;

    final recentFreeFall = _lastFreeFallTime != null &&
        now.difference(_lastFreeFallTime!).inMilliseconds <= 1200;

    final isHardImpact = _lastAccelMag >= _impactThreshold;
    final isModeratePostFreeFall =
        recentFreeFall && _lastAccelMag >= _moderateImpactThreshold;
    final isSudden = _isSuddenMovement();
    final isRotational = _lastGyroMag >= _gyroscopeThreshold;

    if (isHardImpact && (isRotational || isSudden || recentFreeFall)) {
      return true;
    }
    if (isModeratePostFreeFall && (isRotational || isSudden)) {
      return true;
    }
    return false;
  }

  bool _isSuddenMovement() {
    if (_magnitudeWindow.length < 3) return false;
    final len = _magnitudeWindow.length;
    final diff1 = (_magnitudeWindow[len - 1] - _magnitudeWindow[len - 2]).abs();
    final diff2 = (_magnitudeWindow[len - 2] - _magnitudeWindow[len - 3]).abs();
    return diff1 >= _suddenJumpThreshold || diff2 >= _suddenJumpThreshold;
  }

  void _triggerFallDetection(DateTime now, {bool immediateConfirm = false}) {
    if (_isInFallState || isAnyFallOverlayActive) return;
    if (_lastFallTime != null &&
        now.difference(_lastFallTime!).inMilliseconds < _cooldownTimeMs) {
      return;
    }

    _isInFallState = true;
    isAnyFallOverlayActive = true;
    _lastFallTime = now;

    onFallDetected(
      FallEvent(
        status: FallStatus.potential,
        timestamp: now,
        confidence: _calculateConfidence(),
        details: FallDetails(
          accelerationMagnitude: _lastAccelMag,
          gyroscopeMagnitude: _lastGyroMag,
        ),
      ),
    );

    if (!immediateConfirm) {
      _confirmTimer?.cancel();
      _confirmTimer = Timer(const Duration(milliseconds: 1500), _confirmFall);
    }
  }

  void _confirmFall() {
    if (!_isInFallState) return;
    final confidence = _calculateConfidence();
    if (confidence < 0.35) {
      _isInFallState = false;
      isAnyFallOverlayActive = false;
      onFallDetected(
        FallEvent(
          status: FallStatus.falseAlarm,
          timestamp: DateTime.now(),
          confidence: confidence,
        ),
      );
    }
  }

  double _calculateConfidence() {
    double confidence = 0.25;
    if (_lastAccelMag >= 22.0) {
      confidence += 0.45;
    } else if (_lastAccelMag >= _impactThreshold) {
      confidence += 0.35;
    } else if (_lastAccelMag >= _moderateImpactThreshold) {
      confidence += 0.2;
    }

    if (_lastGyroMag >= 4.0) {
      confidence += 0.25;
    } else if (_lastGyroMag >= _gyroscopeThreshold) {
      confidence += 0.15;
    }

    if (_isSuddenMovement()) {
      confidence += 0.15;
    }

    return math.min(confidence, 1.0);
  }

  void resolveFall() {
    _confirmTimer?.cancel();
    _confirmTimer = null;
    if (_isInFallState) {
      isAnyFallOverlayActive = false;
    }
    _isInFallState = false;
    onFallResolved?.call();
  }

  void dispose() {
    stopFallDetection();
  }
}

enum FallStatus { potential, detected, resolved, falseAlarm }

class FallEvent {
  final FallStatus status;
  final DateTime timestamp;
  final double confidence;
  final FallDetails? details;

  FallEvent({
    required this.status,
    required this.timestamp,
    required this.confidence,
    this.details,
  });
}

class FallDetails {
  final double accelerationMagnitude;
  final double gyroscopeMagnitude;

  FallDetails({
    required this.accelerationMagnitude,
    required this.gyroscopeMagnitude,
  });
}
