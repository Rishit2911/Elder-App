import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:intl/intl.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/step_history_model.dart';

/// Tracks daily walking steps using device accelerometer peak detection
/// and persists 30-day step history locally in SharedPreferences.
class StepTrackingService {
  static final StepTrackingService _instance = StepTrackingService._internal();
  factory StepTrackingService() => _instance;
  StepTrackingService._internal();

  static const String _kGoalKey = 'daily_steps_goal';
  static const String _kStepsKey = 'current_steps';
  static const String _kLastDateKey = 'last_reset_date';
  static const String _kHistoryKey = 'step_history_v1';
  static const int _defaultGoal = 8000;

  final StreamController<int> _stepCountController = StreamController<int>.broadcast();
  Stream<int> get stepCountStream => _stepCountController.stream;

  int _currentSteps = 0;
  int _dailyGoal = _defaultGoal;
  bool _initialized = false;
  bool _isListening = false;

  // Accelerometer step peak detector state
  double _gravityEstimate = 9.81;
  bool _armedForPeak = false;
  DateTime? _lastStepTime;
  StreamSubscription<AccelerometerEvent>? _accelSub;
  DateTime? _lastSavedAt;

  int getCurrentSteps() => _currentSteps;
  int get dailyGoal => _dailyGoal;
  bool get isSensorActive => _isListening;

  Future<void> init() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _dailyGoal = prefs.getInt(_kGoalKey) ?? _defaultGoal;
      await _checkForDayReset(prefs);
      _currentSteps = prefs.getInt(_kStepsKey) ?? 0;
      await _upsertTodayHistory(prefs, _currentSteps);
    } catch (_) {}

    _initialized = true;
    _emitSteps();
    startListening();
  }

  void startListening() {
    if (_isListening) return;
    _isListening = true;
    runZonedGuarded(() {
      _accelSub = accelerometerEventStream().listen(
        (event) => processAccelerometerSample(event.x, event.y, event.z),
        onError: (_) {
          _isListening = false;
        },
        cancelOnError: false,
      );
    }, (_, __) {
      _isListening = false;
    });
  }

  /// Stops accelerometer listening without closing the broadcast stream so
  /// dashboard tabs remain valid across lifecycle transitions.
  Future<void> stopListening() async {
    _isListening = false;
    await _accelSub?.cancel();
    _accelSub = null;
  }

  /// Physics-based accelerometer step detector. Returns true if a step was counted.
  bool processAccelerometerSample(
    double ax,
    double ay,
    double az, {
    DateTime? timestamp,
  }) {
    final now = timestamp ?? DateTime.now();
    final mag = math.sqrt(ax * ax + ay * ay + az * az);

    // Smooth gravity estimate while excluding extreme impacts
    if (mag > 6.0 && mag < 18.0) {
      _gravityEstimate = 0.9 * _gravityEstimate + 0.1 * mag;
    }

    final linearDelta = mag - _gravityEstimate;

    if (linearDelta < -0.35) {
      _armedForPeak = true;
      return false;
    }

    if (_armedForPeak && linearDelta >= 1.35 && linearDelta <= 12.0) {
      final elapsedMs = _lastStepTime != null
          ? now.difference(_lastStepTime!).inMilliseconds
          : 1000;
      if (elapsedMs >= 280) {
        _armedForPeak = false;
        _lastStepTime = now;
        _currentSteps++;
        _emitSteps();
        _schedulePersist(now);
        return true;
      }
    }
    return false;
  }

  void _schedulePersist(DateTime now) {
    if (_lastSavedAt == null || now.difference(_lastSavedAt!).inSeconds >= 3) {
      _lastSavedAt = now;
      unawaited(_persistCurrentState());
    }
  }

  Future<void> _persistCurrentState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await _checkForDayReset(prefs);
      await prefs.setInt(_kStepsKey, _currentSteps);
      await _upsertTodayHistory(prefs, _currentSteps);
    } catch (_) {}
  }

  Future<void> _checkForDayReset(SharedPreferences prefs) async {
    final todayStr = DateFormat('yyyy-MM-dd').format(DateTime.now());
    final lastResetStr = prefs.getString(_kLastDateKey);

    if (lastResetStr != todayStr) {
      if (lastResetStr != null) {
        final prevSteps = prefs.getInt(_kStepsKey) ?? _currentSteps;
        await _saveHistoryForDate(prefs, DateTime.parse(lastResetStr), prevSteps);
        _currentSteps = 0;
        await prefs.setInt(_kStepsKey, 0);
      }
      await prefs.setString(_kLastDateKey, todayStr);
    }
  }

  Future<void> _upsertTodayHistory(SharedPreferences prefs, int steps) async {
    final todayStr = DateFormat('yyyy-MM-dd').format(DateTime.now());
    await _saveHistoryForDate(prefs, DateTime.parse(todayStr), steps);
  }

  Future<void> _saveHistoryForDate(
    SharedPreferences prefs,
    DateTime day,
    int steps,
  ) async {
    final existing = await getStepHistory(days: 30);
    final updated = List<StepHistoryModel>.from(existing);
    final idx = updated.indexWhere(
      (e) => e.date.year == day.year && e.date.month == day.month && e.date.day == day.day,
    );

    final entry = StepHistoryModel(date: day, steps: steps, goal: _dailyGoal);
    if (idx >= 0) {
      updated[idx] = entry;
    } else {
      updated.add(entry);
    }

    updated.sort((a, b) => a.date.compareTo(b.date));
    final trimmed = updated.length > 30 ? updated.sublist(updated.length - 30) : updated;
    await prefs.setString(
      _kHistoryKey,
      jsonEncode(trimmed.map((e) => e.toJson()).toList()),
    );
  }

  Future<void> setDailyGoal(int goal) async {
    if (goal < 500) return;
    _dailyGoal = goal;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_kGoalKey, goal);
      await _upsertTodayHistory(prefs, _currentSteps);
    } catch (_) {}
    _emitSteps();
  }

  Future<void> addManualSteps(int steps) async {
    if (steps <= 0) return;
    _currentSteps += steps;
    _emitSteps();
    await _persistCurrentState();
  }

  /// Resets in-memory state cleanly for isolated automated unit tests.
  void resetForTesting() {
    _currentSteps = 0;
    _dailyGoal = _defaultGoal;
    _gravityEstimate = 9.81;
    _armedForPeak = false;
    _lastStepTime = null;
    _lastSavedAt = null;
    _initialized = false;
  }

  Future<List<StepHistoryModel>> getStepHistory({int days = 7}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!_initialized) {
        _dailyGoal = prefs.getInt(_kGoalKey) ?? _defaultGoal;
        _currentSteps = prefs.getInt(_kStepsKey) ?? _currentSteps;
      }

      final raw = prefs.getString(_kHistoryKey);
      final List<StepHistoryModel> parsed = [];
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map<String, dynamic>) {
              parsed.add(StepHistoryModel.fromJson(item));
            }
          }
        }
      }

      final now = DateTime.now();
      final todayDate = DateTime(now.year, now.month, now.day);
      final hasToday = parsed.any(
        (e) =>
            e.date.year == todayDate.year &&
            e.date.month == todayDate.month &&
            e.date.day == todayDate.day,
      );
      if (!hasToday) {
        parsed.add(
          StepHistoryModel(date: todayDate, steps: _currentSteps, goal: _dailyGoal),
        );
      }

      parsed.sort((a, b) => a.date.compareTo(b.date));
      if (parsed.length > days) {
        return parsed.sublist(parsed.length - days);
      }
      return parsed;
    } catch (_) {
      final now = DateTime.now();
      return [
        StepHistoryModel(
          date: DateTime(now.year, now.month, now.day),
          steps: _currentSteps,
          goal: _dailyGoal,
        ),
      ];
    }
  }

  Future<WeeklyStepSummary> getWeeklySummary() async {
    final history = await getStepHistory(days: 7);
    final now = DateTime.now();
    final completeHistory = List<StepHistoryModel>.from(history);

    for (int i = 0; i < 7; i++) {
      final d = DateTime(now.year, now.month, now.day - i);
      final exists = completeHistory.any(
        (e) => e.date.year == d.year && e.date.month == d.month && e.date.day == d.day,
      );
      if (!exists) {
        completeHistory.add(
          StepHistoryModel(date: d, steps: 0, goal: _dailyGoal),
        );
      }
    }

    completeHistory.sort((a, b) => a.date.compareTo(b.date));
    return WeeklyStepSummary.fromSteps(completeHistory);
  }

  void _emitSteps() {
    if (!_stepCountController.isClosed) {
      _stepCountController.add(_currentSteps);
    }
  }
}
