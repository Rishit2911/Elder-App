import 'dart:async';
import 'dart:math' as math;
import 'package:sensors_plus/sensors_plus.dart';

class FallDetectionService {
  final void Function(FallEvent) onFallDetected;
  final void Function()? onFallResolved;

  StreamSubscription<AccelerometerEvent>? _accelerometerSubscription;
  StreamSubscription<GyroscopeEvent>? _gyroscopeSubscription;

  static const double _fallAccelerationThreshold = 12.0;
  static const double _gyroscopeThreshold = 3.0;
  static const int _cooldownTimeMs = 10000;

  bool _isFallDetectionActive = false;
  bool _isInFallState = false;
  DateTime? _lastFallTime;

  AccelerometerEvent? _lastAccelerometerEvent;
  GyroscopeEvent? _lastGyroscopeEvent;

  final List<AccelerometerEvent> _accelerationWindow = [];
  static const int _windowSize = 5;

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
    _accelerationWindow.clear();

    _accelerometerSubscription = accelerometerEvents.listen(
      _onAccelerometerEvent,
      onError: (e) {},
      onDone: () => _isFallDetectionActive = false,
    );

    _gyroscopeSubscription = gyroscopeEvents.listen(
      _onGyroscopeEvent,
      onError: (e) {},
      onDone: () => _isFallDetectionActive = false,
    );
  }

  void stopFallDetection() {
    _accelerometerSubscription?.cancel();
    _gyroscopeSubscription?.cancel();
    _accelerometerSubscription = null;
    _gyroscopeSubscription = null;
    _isFallDetectionActive = false;
    _isInFallState = false;
    _accelerationWindow.clear();
  }

  void _onAccelerometerEvent(AccelerometerEvent event) {
    if (!_isFallDetectionActive) return;
    if (_isInFallState) return;

    _lastAccelerometerEvent = event;
    _accelerationWindow.add(event);

    if (_accelerationWindow.length > _windowSize) {
      _accelerationWindow.removeAt(0);
    }

    _checkForFall();
  }

  void _onGyroscopeEvent(GyroscopeEvent event) {
    if (!_isFallDetectionActive) return;
    if (_isInFallState) return;

    _lastGyroscopeEvent = event;
    _checkForFall();
  }

  void _checkForFall() {
    if (_accelerationWindow.length < _windowSize) return;
    if (_lastAccelerometerEvent == null) return;

    final isPotentialFall = _detectFallPattern();

    if (isPotentialFall && !_isInFallState) {
      _triggerFallDetection();
    }
  }

  bool _detectFallPattern() {
    if (_lastAccelerometerEvent == null) return false;

    final event = _lastAccelerometerEvent!;
    final magnitude = math.sqrt(
      event.x * event.x + event.y * event.y + event.z * event.z,
    );

    final isRapidMovement = magnitude > _fallAccelerationThreshold;

    if (!isRapidMovement) return false;

    final isRotational = _lastGyroscopeEvent != null &&
        (_lastGyroscopeEvent!.x.abs() > _gyroscopeThreshold ||
            _lastGyroscopeEvent!.y.abs() > _gyroscopeThreshold ||
            _lastGyroscopeEvent!.z.abs() > _gyroscopeThreshold);

    final isSudden = _isSuddenMovement();

    return isRapidMovement && (isRotational || isSudden);
  }

  bool _isSuddenMovement() {
    if (_accelerationWindow.length < 3) return false;

    final recent = _accelerationWindow.take(3);
    final magnitudes = recent.map((e) {
      return math.sqrt(e.x * e.x + e.y * e.y + e.z * e.z);
    }).toList();

    if (magnitudes.length < 3) return false;

    final diff1 = magnitudes[1] - magnitudes[0];
    final diff2 = magnitudes[2] - magnitudes[1];

    return diff1.abs() > 4.0 || diff2.abs() > 4.0;
  }

  void _triggerFallDetection() {
    if (_isInFallState) return;

    final now = DateTime.now();
    if (_lastFallTime != null) {
      final elapsed = now.difference(_lastFallTime!).inMilliseconds;
      if (elapsed < _cooldownTimeMs) return;
    }

    _isInFallState = true;
    _lastFallTime = now;

    onFallDetected(FallEvent(
      status: FallStatus.potential,
      timestamp: now,
      confidence: _calculateConfidence(),
    ));

    Timer(const Duration(milliseconds: 3000), _confirmFall);
  }

  Future<void> _confirmFall() async {
    if (!_isInFallState) return;

    final confidence = await _calculateFallConfidence();

    if (confidence > 0.7) {
      onFallDetected(FallEvent(
        status: FallStatus.detected,
        timestamp: DateTime.now(),
        confidence: confidence,
        details: FallDetails(
          accelerationMagnitude: _lastAccelerometerEvent != null
              ? math.sqrt(
                  _lastAccelerometerEvent!.x * _lastAccelerometerEvent!.x +
                      _lastAccelerometerEvent!.y * _lastAccelerometerEvent!.y +
                      _lastAccelerometerEvent!.z * _lastAccelerometerEvent!.z,
                )
              : 0,
          gyroscopeMagnitude: _lastGyroscopeEvent != null
              ? math.sqrt(
                  _lastGyroscopeEvent!.x * _lastGyroscopeEvent!.x +
                      _lastGyroscopeEvent!.y * _lastGyroscopeEvent!.y +
                      _lastGyroscopeEvent!.z * _lastGyroscopeEvent!.z,
                )
              : 0,
        ),
      ));
    } else {
      _isInFallState = false;
      onFallDetected(FallEvent(
        status: FallStatus.falseAlarm,
        timestamp: DateTime.now(),
        confidence: confidence,
      ));
    }
  }

  double _calculateConfidence() {
    if (_lastAccelerometerEvent == null) return 0;

    final event = _lastAccelerometerEvent!;
    final magnitude = math.sqrt(
      event.x * event.x + event.y * event.y + event.z * event.z,
    );

    double confidence = 0;

    if (magnitude > 15) {
      confidence += 0.4;
    } else if (magnitude > 12) {
      confidence += 0.25;
    } else {
      confidence += 0.15;
    }

    if (_lastGyroscopeEvent != null) {
      final gyroMag = math.sqrt(
        _lastGyroscopeEvent!.x * _lastGyroscopeEvent!.x +
            _lastGyroscopeEvent!.y * _lastGyroscopeEvent!.y +
            _lastGyroscopeEvent!.z * _lastGyroscopeEvent!.z,
      );

      if (gyroMag > 5) {
        confidence += 0.35;
      } else if (gyroMag > 3) {
        confidence += 0.2;
      } else {
        confidence += 0.1;
      }
    }

    if (_isSuddenMovement()) {
      confidence += 0.2;
    }

    return math.min(confidence, 1.0);
  }

  Future<double> _calculateFallConfidence() async {
    if (_accelerationWindow.isEmpty) return 0;

    double maxMagnitude = 0;
    for (final event in _accelerationWindow) {
      final magnitude = math.sqrt(
        event.x * event.x + event.y * event.y + event.z * event.z,
      );
      if (magnitude > maxMagnitude) {
        maxMagnitude = magnitude;
      }
    }

    return _calculateConfidence();
  }

  void resolveFall() {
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