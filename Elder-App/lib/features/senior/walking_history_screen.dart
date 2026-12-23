import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';
import '../../data/models/step_history_model.dart';
import '../../data/services/step_tracking_service.dart';

class WalkingHistoryScreen extends StatefulWidget {
  final String? seniorId;
  final int? initialSteps;
  final int? initialGoal;

  const WalkingHistoryScreen({
    super.key,
    this.seniorId,
    this.initialSteps,
    this.initialGoal,
  });

  @override
  State<WalkingHistoryScreen> createState() => _WalkingHistoryScreenState();
}

class _WalkingHistoryScreenState extends State<WalkingHistoryScreen> {
  late StepTrackingService _stepService;
  List<StepHistoryModel> _stepHistory = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _stepService = StepTrackingService();
    _loadStepHistory();
  }

  Future<void> _loadStepHistory() async {
    final history = await _stepService.getStepHistory(days: 7);
    if (!mounted) return;
    setState(() {
      _stepHistory = history;
      _isLoading = false;
    });
  }

  @override
  void dispose() {
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.primaryBlue,
        title: const Text(
          'Walking History',
          style: TextStyle(
            fontWeight: FontWeight.w800,
            color: Colors.white,
          ),
        ),
        centerTitle: true,
        elevation: 0,
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_stepHistory.isEmpty) {
      return _buildEmptyState();
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 16),

          // Weekly Summary Card
          _buildWeeklySummaryCard(),

          const SizedBox(height: 24),

          // Daily Steps Bar Chart
          _buildBarChartSection(),

          const SizedBox(height: 24),

          // Step Goals & Achievements
          _buildGoalsSection(),
        ],
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(
            Icons.show_chart,
            size: 80,
            color: AppColors.primaryLight,
          ),
          const SizedBox(height: 24),
          const Text(
            'No Walking History Yet',
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: AppColors.navy,
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            'Start walking today and track your daily steps!\nSteps are automatically recorded from your device.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14,
              color: AppColors.textSecondary,
              height: 1.4,
            ),
          ),
          if (widget.initialSteps != null && widget.initialGoal != null) ...[
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              decoration: BoxDecoration(
                color: AppColors.primaryBlue.withAlpha(26),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.primaryBlue.withAlpha(77)),
              ),
              child: Column(
                children: [
                  Text(
                    'Current: ${widget.initialSteps} / ${widget.initialGoal} steps',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primaryBlue,
                    ),
                  ),
                  const SizedBox(height: 8),
                  LinearProgressIndicator(
                    value: widget.initialSteps! / widget.initialGoal!,
                    backgroundColor: AppColors.primaryBlue.withAlpha(51),
                    valueColor: const AlwaysStoppedAnimation<Color>(AppColors.primaryBlue),
                    minHeight: 8,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 30),
          ElevatedButton.icon(
            onPressed: () {
              Navigator.pop(context);
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primaryBlue,
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            icon: const Icon(Icons.directions_walk, size: 20),
            label: const Text(
              'Back to Dashboard',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWeeklySummaryCard() {
    final totalSteps = _stepHistory.fold<int>(0, (sum, s) => sum + s.steps);
    final avgSteps = _stepHistory.isNotEmpty ? totalSteps ~/ _stepHistory.length : 0;
    final bestDay = _stepHistory.reduce((a, b) => a.steps > b.steps ? a : b);
    final daysAchieved = _stepHistory.where((s) => s.isGoalAchieved).length;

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
          Row(
            children: [
              const Icon(Icons.show_chart, color: AppColors.primaryBlue, size: 24),
              const SizedBox(width: 8),
              const Text(
                'Weekly Summary',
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
              _buildSummaryMetric('Best', '$bestDay', 'steps'),
              _buildSummaryMetric('Goal Days', '$daysAchieved/7', 'completed'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSummaryMetric(String label, String value, String suffix) {
    return Column(
      children: [
        Text(value, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: AppColors.navy)),
        Text('$label\n$suffix', textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
      ],
    );
  }

  Widget _buildBarChartSection() {
    // Ensure we have 7 days of data
    final now = DateTime.now();
    final completeHistory = List<StepHistoryModel>.from(_stepHistory.reversed);

    while (completeHistory.length < 7) {
      completeHistory.add(StepHistoryModel(date: DateTime(now.year, now.month, now.day - completeHistory.length), steps: 0, goal: 10000));
    }

    completeHistory.sort((a, b) => a.date.compareTo(b.date));

    final maxValue = completeHistory.map((e) => e.steps).fold<int>(0, (prev, e) => e > prev ? e : prev);
    final chartHeight = 200.0;
    final barWidth = 36.0;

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
          const Padding(
            padding: EdgeInsets.only(left: 16, bottom: 8),
            child: Text(
              'Daily Steps (Last 7 Days)',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.navy),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 220,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                // Y-axis labels
                Row(
                  mainAxisAlignment: MainAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 40,
                      child: Text(
                        '${(maxValue * 0.8).toInt()}\n~(80%)',
                        textAlign: TextAlign.right,
                        style: const TextStyle(fontSize: 10, color: AppColors.textSecondary),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),

                // Bar chart area
                Expanded(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: List.generate(7, (index) {
                      final stepData = completeHistory[index];
                      final height = maxValue > 0 ? ((stepData.steps / maxValue) * chartHeight).toDouble() : 0.0;

                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // Bar
                          Container(
                            width: barWidth,
                            height: height,
                            decoration: BoxDecoration(
                              color: stepData.steps >= stepData.goal
                                  ? AppColors.mintGreen
                                  : const Color(0xFF3B82F6),
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                          const SizedBox(height: 6),
                          // Day label
                          Text(
                            stepData.dayOfWeek,
                            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
                          ),
                          const SizedBox(height: 2),
                          // Steps value
                          Text(
                            '${stepData.steps ~/ 1000}k',
                            style: TextStyle(fontSize: 12, fontWeight: stepData.steps >= stepData.goal ? FontWeight.w800 : FontWeight.w600, color: stepData.steps >= stepData.goal ? AppColors.mintGreen : AppColors.primaryBlue),
                          ),
                        ],
                      );
                    }),
                  ),
                ),
              ],
            ),
          ),

          // X-axis label
          Padding(
            padding: const EdgeInsets.only(top: 8.0),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Expanded(
                  child: Text(
                    'Goal: Each bar represents 10,000 steps',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGoalsSection() {
    final totalSteps = _stepHistory.fold<int>(0, (sum, s) => sum + s.steps);
    final totalGoal = _stepHistory.isNotEmpty ? _stepHistory.first.goal * _stepHistory.length : 70000;
    final progress = totalGoal > 0 ? (totalSteps / totalGoal) * 100 : 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            'Weekly Progress',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.navy),
          ),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(18),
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
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Daily Steps Goal: ${_stepHistory.isNotEmpty ? _stepHistory.first.goal : 10000}',
                    style: const TextStyle(fontWeight: FontWeight.w600, color: AppColors.navy),
                  ),
                  Text(
                    progress >= 100 ? 'Goal Achieved! 🎉' : '${progress.toStringAsFixed(0)}% Complete',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: progress >= 100 ? AppColors.mintGreen : AppColors.primaryBlue,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Stack(
                children: [
                  Container(
                    height: 12,
                    decoration: BoxDecoration(
                      color: const Color(0xFFE0E0E0),
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                  Container(
                    height: 12,
                    width: (MediaQuery.of(context).size.width - 32 - 32) * (progress / 100.0).clamp(0.0, 1.0),
                    decoration: BoxDecoration(
                      color: progress >= 100 ? AppColors.mintGreen : AppColors.primaryBlue,
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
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
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Weekly Target', style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                      Text('$totalGoal', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.navy)),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}