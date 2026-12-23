import 'package:flutter/material.dart';
import '../theme/app_colors.dart';
import '../../data/models/user_model.dart';
import '../../data/services/auth_api_service.dart';
import '../../features/admin/admin_dashboard_screen.dart';
import '../../features/auth/login_screen.dart';
import '../../features/caregiver/caregiver_dashboard_screen.dart';
import '../../features/doctor/doctor_dashboard_screen.dart';
import '../../features/family/family_dashboard_screen.dart';
import '../../features/senior/senior_dashboard_screen.dart';

/// Explicit opt-in flag for evaluation persona switching (disabled by default).
const bool allowDemoPersonaSwitch = bool.fromEnvironment(
  'ENABLE_DEMO_PERSONA_SWITCH',
  defaultValue: false,
);

/// Returns true only when [user] is authenticated and explicitly authorized
/// (admin role or explicit demo persona-switch flag) to switch personas.
bool canSwitchPersona({UserModel? user}) {
  final auth = AuthApiService();
  final activeUser = user ?? auth.currentUser;
  if (!auth.isAuthenticated || activeUser == null) {
    return false;
  }
  return activeUser.role == UserRole.admin || allowDemoPersonaSwitch;
}

/// Returns true when [user] is permitted to view [targetRole]'s dashboard.
bool canAccessRoleDashboard(UserModel user, UserRole targetRole) {
  return user.role == targetRole || canSwitchPersona(user: user);
}

/// Returns the root dashboard widget for a given [UserRole].
Widget dashboardForRole(UserRole role) {
  switch (role) {
    case UserRole.senior:
      return const SeniorDashboardScreen();
    case UserRole.family:
      return const FamilyDashboardScreen();
    case UserRole.caregiver:
      return const CaregiverDashboardScreen();
    case UserRole.doctor:
      return const DoctorDashboardScreen();
    case UserRole.admin:
      return const AdminDashboardScreen();
  }
}

/// Enforces authentication and role checks on direct [MaterialPageRoute]
/// dashboard navigation. Returns false and blocks navigation when unauthorized.
Future<bool> navigateToProtectedDashboard(
  BuildContext context, {
  required UserRole targetRole,
  bool replace = false,
  bool clearStack = false,
  bool isPersonaSwitch = false,
}) async {
  final auth = AuthApiService();
  final user = auth.currentUser;

  if (!auth.isAuthenticated || user == null) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please sign in to access this dashboard.'),
          backgroundColor: Colors.redAccent,
        ),
      );
      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(builder: (_) => LoginScreen(initialRole: targetRole)),
        (route) => false,
      );
    }
    return false;
  }

  final allowed = isPersonaSwitch
      ? canSwitchPersona(user: user)
      : canAccessRoleDashboard(user, targetRole);
  if (!allowed) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Access denied: ${user.role.name} account cannot open ${targetRole.name} dashboard.',
          ),
          backgroundColor: Colors.redAccent,
        ),
      );
    }
    return false;
  }

  if (!context.mounted) return false;
  final allowedRoles = isPersonaSwitch
      ? <UserRole>[targetRole, user.role, UserRole.admin]
      : <UserRole>[targetRole, UserRole.admin];
  final route = MaterialPageRoute(
    builder: (_) => AuthRouteGuard(
      allowedRoles: allowedRoles,
      loginHintRole: targetRole,
      childBuilder: (_) => dashboardForRole(targetRole),
    ),
  );

  if (clearStack) {
    Navigator.pushAndRemoveUntil(context, route, (r) => false);
  } else if (replace) {
    Navigator.pushReplacement(context, route);
  } else {
    Navigator.push(context, route);
  }
  return true;
}

/// Revokes backend refresh token (when reachable), clears local session state,
/// and navigates to [LoginScreen] clearing the navigation stack.
Future<void> performSignOut(
  BuildContext context, {
  UserRole initialRole = UserRole.senior,
}) async {
  await AuthApiService().logout();
  if (!context.mounted) return;
  Navigator.pushAndRemoveUntil(
    context,
    MaterialPageRoute(builder: (_) => LoginScreen(initialRole: initialRole)),
    (route) => false,
  );
}

/// Enforces authenticated session restoration and role authorization for routes.
class AuthRouteGuard extends StatefulWidget {
  final List<UserRole> allowedRoles;
  final UserRole loginHintRole;
  final WidgetBuilder childBuilder;

  const AuthRouteGuard({
    super.key,
    required this.allowedRoles,
    required this.loginHintRole,
    required this.childBuilder,
  });

  @override
  State<AuthRouteGuard> createState() => _AuthRouteGuardState();
}

class _AuthRouteGuardState extends State<AuthRouteGuard> {
  final AuthApiService _authService = AuthApiService();
  late Future<bool> _authCheckFuture;

  @override
  void initState() {
    super.initState();
    _authCheckFuture = _resolveAuth();
  }

  Future<bool> _resolveAuth() async {
    if (_authService.isAuthenticated) {
      return true;
    }
    final restored = await _authService.restoreSession();
    if (!restored) {
      return false;
    }
    try {
      return await _authService.refreshAccessToken();
    } catch (_) {
      return _authService.isAuthenticated;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_authService.isAuthenticated && _authService.currentUser != null) {
      return _authorizeOrReject(context, _authService.currentUser!);
    }

    return FutureBuilder<bool>(
      future: _authCheckFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        final user = _authService.currentUser;
        if (snapshot.data != true || user == null) {
          return LoginScreen(initialRole: widget.loginHintRole);
        }
        return _authorizeOrReject(context, user);
      },
    );
  }

  Widget _authorizeOrReject(BuildContext context, UserModel user) {
    final isAuthorized =
        widget.allowedRoles.contains(user.role) || canSwitchPersona(user: user);
    if (isAuthorized) {
      return widget.childBuilder(context);
    }

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('Access Restricted')),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.lock_outline_rounded, size: 56, color: AppColors.coralRed),
              const SizedBox(height: 16),
              const Text(
                'Access Denied',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: AppColors.navy),
              ),
              const SizedBox(height: 8),
              Text(
                'Your ${user.role.name} account is not authorized to open this screen.',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 15, color: AppColors.textSecondary),
              ),
              const SizedBox(height: 20),
              ElevatedButton(
                onPressed: () {
                  navigateToProtectedDashboard(
                    context,
                    targetRole: user.role,
                    replace: true,
                  );
                },
                child: const Text('Go to My Dashboard'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
