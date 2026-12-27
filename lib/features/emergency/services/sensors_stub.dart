// Stub implementation for sensors_plus
// Disabled due to SDK version compatibility issues with AGP 9.3.1
// This allows the app to build with compileSdk 36

enum SensorEvent {
  accelerometer,
  gyroscope,
  magnetometer,
  linearAccelerometer,
  rotationVector,
}

class AccelerometerEvent {
  final double x, y, z;
  const AccelerometerEvent(this.x, this.y, this.z);
}

class GyroscopeEvent {
  final double x, y, z;
  const GyroscopeEvent(this.x, this.y, this.z);
}

Stream<AccelerometerEvent> accelerometerEvents = const Stream.empty();
Stream<GyroscopeEvent> gyroscopeEvents = const Stream.empty();

class SensorsPlusStub {
  static Stream<AccelerometerEvent> get accelerometerEvents =>
      const Stream.empty();
  static Stream<GyroscopeEvent> get gyroscopeEvents =>
      const Stream.empty();
}