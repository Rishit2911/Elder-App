import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';
import '../../data/models/step_history_model.dart';
import '../../data/services/step_tracking_service.dart';

class WalkingHistoryScreen extends StatefulWidget {
  final int? initialSteps;
  final int? initialGoal;

  const WalkingHistoryScreen({
    super.key,
    this.initialSteps,
    this.initialGoal,
  });

  @override
  State<WalkingHistoryScreen> createState() => _WalkingHistoryScreenState();
}

class _WalkingHistoryScreenState extends State<WalkingHistoryScreen> {
  final StepTrackingService _stepService = StepTrackingService();
  StreamSubscription<int>? _stepSub;

  List<StepHistoryModel> _weeklyHistory = [];
  int _currentSteps = 0;
  int _dailyGoal = 8000;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _currentSteps = widget.initialSteps ?? _stepService.getCurrentSteps();
    _dailyGoal = widget.initialGoal ?? _stepService.dailyGoal;
    _stepSub = _stepService.stepCountStream.listen((steps) {
      if (mounted) {
        setState(() {
          _currentSteps = steps;
          _syncTodayInList();
        });
      }
    });
    _loadStepHistory();
  }

  @override
  void dispose() {
    _stepSub?.cancel();
    super.dispose();
  }

  void _syncTodayInList() {
    final now = DateTime.now();
    final idx = _weeklyHistory.indexWhere(
      (e) => e.date.year == now.year && e.date.month == now.month && e.date.day == now.day,
    );
    if (idx >= 0) {
      _weeklyHistory[idx] = StepHistoryModel(
        date: _weeklyHistory[idx].date,
        steps: _currentSteps,
        goal: _dailyGoal,
      );
    }
  }

  Future<void> _loadStepHistory() async {
    await _stepService.init();
    final summary = await _stepService.getWeeklySummary();
    if (!mounted) return;
    setState(() {
      _currentSteps = _stepService.getCurrentSteps();
      _dailyGoal = _stepService.dailyGoal;
      _weeklyHistory = summary.dailySteps;
      _syncTodayInList();
      _isLoading = false;
    });
  }

  Future<void> _showEditGoalDialog() async {
    final controller = TextEditingController(text: '$_dailyGoal');
    final newGoal = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Daily Step Goal'),
        content: TextField(
          controller: controller,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Target steps per day',
            hintText: 'e.g. 5000',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () {
              final parsed = int.tryParse(controller.text.trim());
              if (parsed != null && parsed >= 500) {
                Navigator.pop(ctx, parsed);
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (newGoal != null) {
      await _stepService.setDailyGoal(newGoal);
      await _loadStepHistory();
    }
  }

  String _formatShortSteps(int steps) {
    if (steps >= 1000) {
      final k = steps / 1000;
      return k >= 10 ? '${k.toStringAsFixed(0)}k' : '${k.toStringAsFixed(1)}k';
    }
    return '$steps';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.primaryBlue,
        foregroundColor: Colors.white,
        title: const Text(
          'Walking & Steps',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        centerTitle: true,
        elevation: 0,
        actions: [
          IconButton(
            tooltip: 'Set Daily Goal',
            icon: const Icon(Icons.flag_rounded),
            onPressed: _showEditGoalDialog,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _loadStepHistory,
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildTodayCard(),
                    const SizedBox(height: 18),
                    _buildWeeklySummaryCard(),
                    const SizedBox(height: 18),
                    _buildBarChartSection(),
                    const SizedBox(height: 18),
                    _buildGoalsSection(),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _buildTodayCard() {
    final progress = _dailyGoal > 0 ? (_currentSteps / _dailyGoal).clamp(0.0, 1.0) : 0.0;
    final pct = (progress * 100).toInt();

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: AppColors.cardBorder),
        boxShadow: [
          BoxShadow(color: Colors.black.withAlpha(8), blurRadius: 10, offset: const Offset(0, 2)),
        ],
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.directions_walk_rounded, color: Color(0xFF8B5CF6), size: 22),
                    const SizedBox(width: 6),
                    const Text(
                      'Today\'s Steps',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.navy),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  '$_currentSteps / $_dailyGoal',
                  style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w900, color: Color(0xFF8B5CF6)),
                ),
                const SizedBox(height: 4),
                Text(
                  _stepService.isSensorActive
                      ? 'Auto-counting live from motion sensor'
                      : 'Counts automatically while walking with phone',
                  style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: 78,
            height: 78,
            child: Stack(
              alignment: Alignment.center,
              children: [
                SizedBox(
                  width: 78,
                  height: 78,
                  child: CircularProgressIndicator(
                    value: progress,
                    strokeWidth: 8,
                    backgroundColor: const Color(0xFF8B5CF6).withAlpha(30),
                    valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFF8B5CF6)),
                  ),
                ),
                Text(
                  '$pct%',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.navy),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWeeklySummaryCard() {
    final totalSteps = _weeklyHistory.fold<int>(0, (sum, s) => sum + s.steps);
    final avgSteps = _weeklyHistory.isNotEmpty ? totalSteps ~/ _weeklyHistory.length : 0;
    final bestSteps = _weeklyHistory.fold<int>(0, (m, s) => s.steps > m ? s.steps : m);
    final daysAchieved = _weeklyHistory.where((s) => s.isGoalAchieved).length;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFFE8F5E9), Color(0xFFE0F2F1)],
        ),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFFC8E6C9)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.show_chart_rounded, color: AppColors.primaryBlue, size: 24),
              SizedBox(width: 8),
              Text(
                '7-Day Summary',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.navy),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _buildSummaryMetric('Total', '$totalSteps', 'steps'),
              _buildSummaryMetric('Average', '$avgSteps', 'steps/day'),
              _buildSummaryMetric('Best', '$bestSteps', 'steps'),
              _buildSummaryMetric('Goal Days', '$daysAchieved/7', 'achieved'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSummaryMetric(String label, String value, String suffix) {
    return Column(
      children: [
        Text(value, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.navy)),
        Text('$label\n$suffix', textAlign: TextAlign.center, style: const TextStyle(fontSize: 11.5, color: AppColors.textSecondary)),
      ],
    );
  }

  Widget _buildBarChartSection() {
    final maxSteps = _weeklyHistory.fold<int>(0, (m, e) => e.steps > m ? e.steps : m);
    final chartMax = maxSteps > _dailyGoal ? maxSteps : _dailyGoal;
    const maxBarHeight = 140.0;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: AppColors.cardBorder),
        boxShadow: [
          BoxShadow(color: Colors.black.withAlpha(8), blurRadius: 10, offset: const Offset(0, 2)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Daily Steps (Last 7 Days)',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.navy),
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 195,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: _weeklyHistory.map((stepData) {
                final barHeight = chartMax > 0
                    ? ((stepData.steps / chartMax) * maxBarHeight).clamp(4.0, maxBarHeight)
                    : 4.0;
                final metGoal = stepData.steps >= stepData.goal;
                return Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Text(
                        _formatShortSteps(stepData.steps),
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: metGoal ? FontWeight.w800 : FontWeight.w600,
                          color: metGoal ? AppColors.mintGreen : AppColors.primaryBlue,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Container(
                        width: 24,
                        height: barHeight,
                        decoration: BoxDecoration(
                          color: metGoal ? AppColors.mintGreen : const Color(0xFF3B82F6),
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        stepData.dayOfWeek,
                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 8),
          Center(
            child: Text(
              'Daily Target: $_dailyGoal steps',
              style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGoalsSection() {
    final totalSteps = _weeklyHistory.fold<int>(0, (sum, s) => sum + s.steps);
    final totalGoal = _dailyGoal * (_weeklyHistory.isNotEmpty ? _weeklyHistory.length : 7);
    final ratio = totalGoal > 0 ? (totalSteps / totalGoal).clamp(0.0, 1.0) : 0.0;
    final pct = (ratio * 100).toStringAsFixed(0);

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Daily Goal: $_dailyGoal',
                style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.navy),
              ),
              Text(
                ratio >= 1.0 ? 'Weekly Goal Achieved!' : '$pct% of Weekly Goal',
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  color: ratio >= 1.0 ? AppColors.mintGreen : AppColors.primaryBlue,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: ratio,
              minHeight: 12,
              backgroundColor: const Color(0xFFE0E0E0),
              valueColor: AlwaysStoppedAnimation<Color>(
                ratio >= 1.0 ? AppColors.mintGreen : AppColors.primaryBlue,
              ),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Total Steps', style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                  Text('$totalSteps', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.navy)),
                ],
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  const Text('Weekly Target', style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                  Text('$totalGoal', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.navy)),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}
