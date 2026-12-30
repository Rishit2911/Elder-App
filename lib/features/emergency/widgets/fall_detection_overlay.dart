import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';

class FallDetectionOverlay extends StatefulWidget {
  final int countdownSeconds;
  final VoidCallback? onCancelSOS;
  final VoidCallback? onConfirmSOS;

  const FallDetectionOverlay({
    super.key,
    required this.countdownSeconds,
    this.onCancelSOS,
    this.onConfirmSOS,
  });

  @override
  State<FallDetectionOverlay> createState() => _FallDetectionOverlayState();
}

class _FallDetectionOverlayState extends State<FallDetectionOverlay>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _progress;
  int _remainingSeconds = 0;

  @override
  void initState() {
    super.initState();
    _remainingSeconds = widget.countdownSeconds;
    _controller = AnimationController(
      vsync: this,
      duration: Duration(seconds: widget.countdownSeconds),
    );

    _progress = Tween(begin: 1.0, end: 0.0).animate(_controller)
      ..addListener(() {
        if (!mounted) return;
        setState(() {
          _remainingSeconds = (_progress.value * widget.countdownSeconds).ceil();
          if (_remainingSeconds < 0) _remainingSeconds = 0;
        });
      })
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed) {
          widget.onConfirmSOS?.call();
        }
      });

    _controller.forward();
  }

  @override
  void didUpdateWidget(covariant FallDetectionOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.countdownSeconds != widget.countdownSeconds) {
      _remainingSeconds = widget.countdownSeconds;
      _controller
        ..duration = Duration(seconds: widget.countdownSeconds)
        ..forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      ignoring: false,
      child: Stack(
        children: [
          AnimatedOpacity(
            opacity: 1.0,
            duration: Duration.zero,
            child: Container(
              color: Colors.black87,
            ),
          ),
          Center(
            child: _buildFallDetectionDialog(context),
          ),
        ],
      ),
    );
  }

  Widget _buildFallDetectionDialog(BuildContext context) {
    final isHindi = Localizations.localeOf(context).languageCode == 'hi';

    return Material(
      color: Colors.transparent,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 300),
        builder: (context, value, child) {
          return Transform.scale(scale: value, child: child);
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildFallAnimation(),
              const SizedBox(height: 24),
              _buildTitle(isHindi),
              const SizedBox(height: 16),
              _buildMessage(isHindi, _remainingSeconds),
              const SizedBox(height: 24),
              _buildControls(context, isHindi),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFallAnimation() {
    return SizedBox(
      width: 120,
      height: 120,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Container(
            decoration: BoxDecoration(
              color: AppColors.coralRed.withValues(alpha: 0.1),
              shape: BoxShape.circle,
              border: Border.all(
                color: AppColors.coralRed.withValues(alpha: 0.3),
                width: 2,
              ),
            ),
          ),
          Center(
            child: Icon(
              Icons.warning_amber_rounded,
              size: 60,
              color: AppColors.coralRed,
            ),
          ),
          Positioned(
            bottom: 16,
            left: 0,
            right: 0,
            child: Center(
              child: Container(
                width: 10,
                height: 10,
                decoration: const BoxDecoration(
                  color: AppColors.mintGreen,
                  shape: BoxShape.circle,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTitle(bool isHindi) {
    return Text(
      isHindi ? 'फॉल डिटेक्टेड है!' : 'Fall Detected!',
      style: const TextStyle(
        fontSize: 28,
        fontWeight: FontWeight.w900,
        color: AppColors.coralRed,
        height: 1.1,
      ),
      textAlign: TextAlign.center,
    );
  }

  Widget _buildMessage(bool isHindi, int secondsRemaining) {
    return Column(
      children: [
        Text(
          isHindi
              ? 'क्या आप ठीक हैं? अगर नहीं, तो $secondsRemaining सेकंड में सड़क रोकी जाएगी।'
              : 'Are you okay? SOS will be sent in $secondsRemaining seconds if no action.',
          style: const TextStyle(
            fontSize: 16,
            color: AppColors.navy,
            height: 1.4,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(
            color: AppColors.backgroundWarm,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFF3E5C7)),
          ),
          child: Text(
            isHindi ? 'या सिर्फ टैप करें "मैं ठीक हूँ" (I am okay)' : 'Or just tap "I am okay"',
            style: const TextStyle(
              fontSize: 14,
              color: AppColors.textSecondary,
              fontStyle: FontStyle.italic,
            ),
            textAlign: TextAlign.center,
          ),
        ),
      ],
    );
  }

  Widget _buildControls(BuildContext context, bool isHindi) {
    return Column(
      children: [
        SizedBox(
          height: 60,
          child: Stack(
            alignment: Alignment.center,
            children: [
              SizedBox(
                width: 60,
                height: 60,
                child: CircularProgressIndicator(
                  value: _progress.value,
                  strokeWidth: 6,
                  backgroundColor: AppColors.cardBorder,
                  color: AppColors.coralRed,
                ),
              ),
              Positioned(
                child: Text(
                  '$_remainingSeconds',
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                    color: AppColors.coralRed,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Expanded(
              child: _buildCancelButton(isHindi),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _buildOkayButton(context, isHindi),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildCancelButton(bool isHindi) {
    return TextButton(
      onPressed: widget.onCancelSOS,
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(vertical: 16),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: AppColors.primaryBlue, width: 1.5),
        ),
      ),
      child: Text(
        isHindi ? 'मैं ठीक हूँ' : 'I am okay',
        style: const TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w800,
          color: AppColors.primaryBlue,
        ),
      ),
    );
  }

  Widget _buildOkayButton(BuildContext context, bool isHindi) {
    return ElevatedButton(
      onPressed: widget.onConfirmSOS ??
          () {
            Navigator.of(context).pop();
          },
      style: ElevatedButton.styleFrom(
        backgroundColor: AppColors.coralRed,
        padding: const EdgeInsets.symmetric(vertical: 16),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
      ),
      child: Text(
        isHindi ? 'SOS भेजें' : 'Send SOS',
        style: const TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w800,
          color: Colors.white,
        ),
      ),
    );
  }
}

class FallDetectionConfirmation extends StatelessWidget {
  final int secondsRemaining;
  final VoidCallback? onCancel;
  final VoidCallback? onConfirm;

  const FallDetectionConfirmation({
    super.key,
    required this.secondsRemaining,
    this.onCancel,
    this.onConfirm,
  });

  @override
  Widget build(BuildContext context) {
    final isHindi = Localizations.localeOf(context).languageCode == 'hi';

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      backgroundColor: Colors.white,
      title: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(
            Icons.warning_amber_rounded,
            color: AppColors.coralRed,
            size: 28,
          ),
          const SizedBox(width: 10),
          Text(
            isHindi ? 'फॉल संभावना' : 'Fall Detected',
            style: const TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              color: AppColors.navy,
            ),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            isHindi
                ? 'आपको फॉल होने की संभावना महसूस हुई। क्या आप ठीक हैं?'
                : 'A possible fall was detected. Are you okay?',
            style: const TextStyle(
              fontSize: 16,
              color: AppColors.textSecondary,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          Text(
            isHindi
                ? 'यदि आप ठीक हैं, तो "मैं ठीक हूँ" दबाएं। अन्यथा $secondsRemaining सेकंड में सड़क रोकी भेजी जाएगी।'
                : 'If you are okay, tap "I am okay". Otherwise, SOS will be sent in $secondsRemaining seconds.',
            style: const TextStyle(
              fontSize: 14,
              color: AppColors.textLight,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: AppColors.mintBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.mintGreen),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.info_outline, size: 20, color: AppColors.mintGreen),
                const SizedBox(width: 8),
                Text(
                  'रिमाइंडरर: फॉल डिटेक्शन सक्षम हो सकता है',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppColors.mintGreen,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: onCancel,
          child: Text(
            isHindi ? 'मैं ठीक हूँ' : 'I am okay',
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: AppColors.primaryBlue,
            ),
          ),
        ),
        TextButton(
          onPressed: onConfirm,
          child: Text(
            isHindi ? 'SOS भेजें' : 'Send SOS',
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: AppColors.coralRed,
            ),
          ),
        ),
      ],
      actionsPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
    );
  }
}