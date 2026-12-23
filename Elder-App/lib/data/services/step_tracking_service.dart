import 'dart:async';
import 'package:pedometer/pedometer.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:intl/intl.dart';
import '../models/step_history_model.dart';

class StepTrackingService {
  static final StepTrackingService _instance = StepTrackingService._internal();
  factory StepTrackingService() => _instance;
  StepTrackingService._internal();

  final StreamController<int> _stepCountController = StreamController<int>.broadcast();
  final StreamController<String> _permissionStatusController = StreamController<String>.broadcast();

  Stream<int> get stepCountStream => _stepCountController.stream;
  Stream<String> get permissionStatusStream => _permissionStatusController.stream;

  int _currentSteps = 0;
  int _dailyGoal = 10000;
  bool _isServiceActive = false;
  StreamSubscription<StepCount>? _pedometerSubscription;
  Timer? _periodicTimer;

  final int _goalKey = 10000;

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    _dailyGoal = prefs.getInt('daily_steps_goal') ?? _goalKey;

    await _checkForDayReset();
    await _loadCurrentSteps();

    // Start the step count monitoring with pedometer
    await startStepCount();

    notifyListeners(_currentSteps);
  }

  Future<void> _checkForDayReset() async {
    final prefs = await SharedPreferences.getInstance();
    final lastResetStr = prefs.getString('last_reset_date');

    final today = DateFormat('yyyy-MM-dd').format(DateTime.now());

    if (lastResetStr != today) {
      if (lastResetStr != null) {
        await _saveStepToHistory(_currentSteps);
      }
      _currentSteps = 0;
      await prefs.setString('last_reset_date', today);
      await prefs.setInt('current_steps', 0);
    }
  }

  Future<void> _loadCurrentSteps() async {
    final prefs = await SharedPreferences.getInstance();
    _currentSteps = prefs.getInt('current_steps') ?? 0;
  }

  Future<PermissionStatus> requestPermission() async {
    PermissionStatus status;
    try {
      status = await Permission.activityRecognition.request();
    } catch (e) {
      status = await Permission.sensors.request();
    }

    if (status.isGranted) {
      _permissionStatusController.add('granted');
    } else if (status.isDenied) {
      _permissionStatusController.add('denied');
    } else if (status.isPermanentlyDenied) {
      _permissionStatusController.add('permanently_denied');
    } else {
      _permissionStatusController.add('unknown');
    }

    return status;
  }

  bool isPermissionGranted() {
    return true;
  }

  Future<void> startStepCount() async {
    if (_isServiceActive) return;

    final permission = await requestPermission();
    if (!permission.isGranted) {
      return;
    }

    try {
      final subscription = Pedometer.stepCountStream.listen(
        (StepCount event) {
          _currentSteps = event.steps;
          notifyListeners(_currentSteps);
          _saveCurrentSteps();
        },
        onError: (error) {
          // Step count might not be available on this device
          _startAlternativeStepCount();
        },
      );

      _pedometerSubscription = subscription;
      _isServiceActive = true;
    } catch (e) {
      _startAlternativeStepCount();
    }
  }

  void _startAlternativeStepCount() {
    _periodicTimer = Timer.periodic(const Duration(minutes: 1), (timer) async {
      await _checkForDayReset();
      await _loadCurrentSteps();
      notifyListeners(_currentSteps);
    });
  }

  Future<void> stopStepCount() async {
    _isServiceActive = false;
    await _pedometerSubscription?.cancel();
    _periodicTimer?.cancel();
    _pedometerSubscription = null;
    _periodicTimer = null;
  }

  void notifyListeners(int steps) {
    _stepCountController.add(steps);
  }

  int getCurrentSteps() => _currentSteps;

  int get dailyGoal => _dailyGoal;

  Future<void> setDailyGoal(int goal) async {
    _dailyGoal = goal;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('daily_steps_goal', goal);
  }

  Future<void> _saveCurrentSteps() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('current_steps', _currentSteps);
  }

  Future<void> incrementSteps(int count) async {
    _currentSteps += count;
    await _saveCurrentSteps();
    notifyListeners(_currentSteps);
  }

  Future<void> _saveStepToHistory(int steps) async {
    final prefs = await SharedPreferences.getInstance();

    final today = DateFormat('yyyy-MM-dd').format(DateTime.now());

    final history = await getStepHistory(days: 30);
    final todayDate = DateTime.parse(today);
    final existingIndex = history.indexWhere((e) => e.date.year == todayDate.year && e.date.month == todayDate.month && e.date.day == todayDate.day);

    final updatedHistory = List<StepHistoryModel>.from(history);
    if (existingIndex >= 0) {
      updatedHistory[existingIndex] = StepHistoryModel(
        date: todayDate,
        steps: steps,
        goal: _dailyGoal,
      );
    } else {
      updatedHistory.add(StepHistoryModel(
        date: todayDate,
        steps: steps,
        goal: _dailyGoal,
      ));
    }

    final jsonStr = _encodeHistory(updatedHistory);
    await prefs.setString('step_history', jsonStr);
  }

  String _encodeHistory(List<StepHistoryModel> history) {
    final List<Map<String, dynamic>> jsonList = history.map((e) => e.toJson()).toList();
    return jsonList.toString();
  }

  Future<List<StepHistoryModel>> getStepHistory({int days = 7}) async {
    final prefs = await SharedPreferences.getInstance();
    final historyJson = prefs.getString('step_history');

    if (historyJson == null || historyJson.isEmpty || historyJson == '[]') {
      return [];
    }

    try {
      final List<StepHistoryModel> result = [];

      final matches = RegExp(r'\{[^}]+\}').allMatches(historyJson);
      for (var match in matches) {
        final entry = match.group(0)!;
        final dateMatch = RegExp(r"'date':\s*'([^']+)'").firstMatch(entry);
        final stepsMatch = RegExp(r"'steps':\s*(\d+)").firstMatch(entry);
        final goalMatch = RegExp(r"'goal':\s*(\d+)").firstMatch(entry);

        if (dateMatch != null && stepsMatch != null) {
          result.add(StepHistoryModel(
            date: DateTime.parse(dateMatch.group(1)!),
            steps: int.parse(stepsMatch.group(1)!),
            goal: goalMatch != null ? int.parse(goalMatch.group(1)!) : _dailyGoal,
          ));
        }
      }

      result.sort((a, b) => a.date.compareTo(b.date));
      return result.take(days).toList();
    } catch (e) {
      return [];
    }
  }

  Future<void> addManualSteps(int steps) async {
    _currentSteps += steps;
    await _saveCurrentSteps();
    await _saveStepToHistory(_currentSteps);
    notifyListeners(_currentSteps);
  }

  Future<WeeklyStepSummary> getWeeklySummary() async {
    final history = await getStepHistory(days: 7);

    final now = DateTime.now();
    final completeHistory = List<StepHistoryModel>.from(history);

    for (int i = 0; i < 7; i++) {
      final date = DateTime(now.year, now.month, now.day - i);
      final exists = completeHistory.any((e) =>
        e.date.year == date.year && e.date.month == date.month && e.date.day == date.day
      );
      if (!exists) {
        completeHistory.add(StepHistoryModel(
          date: date,
          steps: 0,
          goal: _dailyGoal,
        ));
      }
    }

    completeHistory.sort((a, b) => a.date.compareTo(b.date));
    return WeeklyStepSummary.fromSteps(completeHistory);
  }

  void dispose() {
    _stepCountController.close();
    _permissionStatusController.close();
    _pedometerSubscription?.cancel();
    _periodicTimer?.cancel();
  }
}