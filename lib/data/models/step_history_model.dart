/// Model for daily step history tracking
class StepHistoryModel {
  final DateTime date;
  final int steps;
  final int goal;

  const StepHistoryModel({
    required this.date,
    required this.steps,
    this.goal = 8000,
  });

  factory StepHistoryModel.fromJson(Map<String, dynamic> json) {
    return StepHistoryModel(
      date: DateTime.parse(json['date'] as String),
      steps: (json['steps'] as num).toInt(),
      goal: (json['goal'] as num?)?.toInt() ?? 8000,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'date': date.toIso8601String(),
      'steps': steps,
      'goal': goal,
    };
  }

  String get dayOfWeek {
    switch (date.weekday) {
      case 1:
        return 'Mon';
      case 2:
        return 'Tue';
      case 3:
        return 'Wed';
      case 4:
        return 'Thu';
      case 5:
        return 'Fri';
      case 6:
        return 'Sat';
      case 7:
        return 'Sun';
      default:
        return '';
    }
  }

  String get formattedDate => '${date.day}/${date.month}/${date.year}';

  bool get isGoalAchieved => steps >= goal;

  double get progressPercentage => goal > 0 ? (steps / goal) * 100 : 0.0;

  StepHistoryModel copyWith({
    DateTime? date,
    int? steps,
    int? goal,
  }) {
    return StepHistoryModel(
      date: date ?? this.date,
      steps: steps ?? this.steps,
      goal: goal ?? this.goal,
    );
  }
}

/// Model for weekly step history summary
class WeeklyStepSummary {
  final List<StepHistoryModel> dailySteps;
  final int totalSteps;
  final int bestDaySteps;
  final double averageSteps;

  const WeeklyStepSummary({
    required this.dailySteps,
    required this.totalSteps,
    required this.bestDaySteps,
    required this.averageSteps,
  });

  factory WeeklyStepSummary.fromSteps(List<StepHistoryModel> steps) {
    final total = steps.fold<int>(0, (sum, s) => sum + s.steps);
    final best = steps.fold<int>(0, (maxVal, s) => s.steps > maxVal ? s.steps : maxVal);
    final avg = steps.isNotEmpty ? total / steps.length : 0.0;

    return WeeklyStepSummary(
      dailySteps: steps,
      totalSteps: total,
      bestDaySteps: best,
      averageSteps: avg,
    );
  }
}
