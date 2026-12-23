import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/widgets/custom_button.dart';
import '../../core/widgets/custom_text_field.dart';
import '../../data/services/auth_api_service.dart';

class ForgotPasswordDialog extends StatefulWidget {
  const ForgotPasswordDialog({super.key});

  @override
  State<ForgotPasswordDialog> createState() => _ForgotPasswordDialogState();
}

class _ForgotPasswordDialogState extends State<ForgotPasswordDialog> {
  final TextEditingController _contactController = TextEditingController();
  final TextEditingController _codeController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  bool _codeRequested = false;
  bool _isResetComplete = false;
  bool _isSubmitting = false;

  @override
  void dispose() {
    _contactController.dispose();
    _codeController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final identifier = _contactController.text.trim();
    if (identifier.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter your email or phone number.')),
      );
      return;
    }

    setState(() => _isSubmitting = true);
    try {
      await AuthApiService().requestPasswordReset(identifier);
      if (!mounted) return;
      setState(() {
        _codeRequested = true;
        _isSubmitting = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSubmitting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          backgroundColor: AppColors.coralRed,
        ),
      );
    }
  }

  Future<void> _confirmReset() async {
    final identifier = _contactController.text.trim();
    final code = _codeController.text.trim();
    final newPass = _passwordController.text;
    final hasLetter = RegExp(r'[A-Za-z]').hasMatch(newPass);
    final hasDigit = RegExp(r'[0-9]').hasMatch(newPass);
    if (code.length < 6 || newPass.length < 8 || !hasLetter || !hasDigit) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enter the 6-digit reset code and a strong password (8+ chars with a letter and digit).'),
          backgroundColor: AppColors.coralRed,
        ),
      );
      return;
    }
    setState(() => _isSubmitting = true);
    try {
      await AuthApiService().confirmPasswordReset(
        emailOrPhone: identifier,
        resetToken: code,
        newPassword: newPass,
      );
      if (!mounted) return;
      setState(() {
        _isResetComplete = true;
        _isSubmitting = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSubmitting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          backgroundColor: AppColors.coralRed,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: const BoxDecoration(
                    color: AppColors.primaryLight,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.lock_reset_rounded,
                    color: AppColors.primaryBlue,
                    size: 26,
                  ),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Text(
                    'Reset Password',
                    style: AppTextStyles.titleMedium,
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (!_codeRequested) ...[
              const Text(
                'Enter your registered email address or mobile number to request a password reset code.',
                style: AppTextStyles.bodyMedium,
              ),
              const SizedBox(height: 16),
              CustomTextField(
                label: 'Email or Mobile Number',
                hint: 'e.g. senior@example.com or +91...',
                prefixIcon: Icons.contact_mail_rounded,
                controller: _contactController,
                keyboardType: TextInputType.emailAddress,
              ),
              const SizedBox(height: 22),
              CustomButton(
                label: _isSubmitting ? 'Requesting...' : 'Request Reset Code',
                onPressed: _isSubmitting ? null : _submit,
              ),
            ] else if (!_isResetComplete) ...[
              Text(
                'If an active account matches "${_contactController.text.trim()}", enter the reset code and choose a new password.',
                style: AppTextStyles.bodySmall,
              ),
              const SizedBox(height: 12),
              CustomTextField(
                label: 'Reset Code',
                hint: '6-digit verification code',
                prefixIcon: Icons.pin_rounded,
                controller: _codeController,
              ),
              const SizedBox(height: 12),
              CustomTextField(
                label: 'New Password',
                hint: 'At least 8 chars, upper, lower & digit',
                prefixIcon: Icons.lock_rounded,
                isPassword: true,
                controller: _passwordController,
              ),
              const SizedBox(height: 18),
              CustomButton(
                label: _isSubmitting ? 'Updating...' : 'Update Password',
                onPressed: _isSubmitting ? null : _confirmReset,
              ),
            ] else ...[
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppColors.mintBg,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: const Column(
                  children: [
                    Icon(
                      Icons.check_circle_rounded,
                      color: AppColors.mintGreen,
                      size: 40,
                    ),
                    SizedBox(height: 10),
                    Text(
                      'Password Updated!',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: AppColors.mintGreen,
                      ),
                    ),
                    SizedBox(height: 6),
                    Text(
                      'Your password has been reset. You can now sign in with your new password.',
                      textAlign: TextAlign.center,
                      style: AppTextStyles.bodySmall,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              CustomButton(
                label: 'Return to Login',
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

