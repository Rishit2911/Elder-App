// Stub implementation for FallDetectionService when sensors_plus is unavailable
class FallDetectionService {
  final void Function(FallEvent)? onFallDetected;
  final void Function()? onFallResolved;

  FallDetectionService({
    required this.onFallDetected,
    this.onFallResolved,
  });

  bool get isFallDetectionActive => false;
  bool get isInFallState => false;

  void startFallDetection() {}
  void stopFallDetection() {}
  void resolveFall() {}
  void dispose() {}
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