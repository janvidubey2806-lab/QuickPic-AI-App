import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../features/admin/admin_categories_screen.dart';
import '../features/admin/admin_content_screen.dart';
import '../features/admin/admin_dashboard_screen.dart';
import '../features/admin/admin_login_screen.dart';
import '../features/admin/admin_manage_photos_screen.dart';
import '../features/admin/admin_settings_screen.dart';
import '../features/ai_face_matching/face_registration_screen.dart';
import '../features/gallery/photo_viewer_screen.dart';
import '../features/home/home_screen.dart';
import '../features/insights/ai_insights_screen.dart';
import '../features/my_photos/my_photos_screen.dart';
import '../features/onboarding/name_entry_screen.dart';
import '../features/onboarding/onboarding_screen.dart';
import '../features/profile/profile_screen.dart';
import '../features/scan/device_scan_screen.dart';
import '../features/splash/splash_screen.dart';
import '../features/video_studio/create_video_screen.dart';
import '../models/scanned_photo_model.dart';
import '../providers/admin_provider.dart';
import '../providers/app_state_provider.dart';
import '../shared/widgets/admin_bottom_nav.dart';
import '../shared/widgets/app_bottom_nav.dart';

class _RouterRefreshNotifier extends ChangeNotifier {
  void trigger() => notifyListeners();
}

final appRouterProvider = Provider<GoRouter>((ref) {
  final refreshNotifier = _RouterRefreshNotifier();
  ref.listen<UserSessionState>(userSessionProvider, (_, _) {
    refreshNotifier.trigger();
  });
  ref.listen<AdminAuthState>(adminAuthProvider, (_, _) {
    refreshNotifier.trigger();
  });
  ref.onDispose(refreshNotifier.dispose);

  return GoRouter(
    initialLocation: '/splash',
    refreshListenable: refreshNotifier,
    redirect: (context, state) {
      final sessionState = ref.read(userSessionProvider);
      final adminAuth = ref.read(adminAuthProvider);
      final path = state.uri.path;
      if (sessionState.isInitializing || adminAuth.isInitializing) {
        return path == '/splash' ? null : '/splash';
      }

      // Enforce Admin Route Security strictly
      if (path.startsWith('/admin')) {
        if (path == '/admin/login') {
          if (adminAuth.isAuthenticated) {
            return adminAuth.mustChangePassword
                ? '/admin/change-password'
                : '/admin/dashboard';
          }
          return null;
        }
        if (!adminAuth.isAuthenticated) {
          return '/admin/login';
        }
        if (adminAuth.mustChangePassword && path != '/admin/change-password') {
          return '/admin/change-password';
        }
        return null;
      }

      const entryRoutes = {
        '/splash',
        '/welcome',
        '/name-entry',
        '/selfie',
        '/scan',
      };

      if (!sessionState.onboardingCompleted) {
        if (entryRoutes.contains(path)) {
          if (path == '/splash') {
            return '/welcome';
          }
          return null;
        }
        return '/welcome';
      }

      if (path == '/' || path.isEmpty) {
        return sessionState.onboardingCompleted ? '/home' : '/welcome';
      }

      if (path == '/splash') {
        return '/home';
      }
      return null;
    },
    errorBuilder: (context, state) => const OnboardingScreen(),
    routes: [
      GoRoute(
        path: '/',
        redirect: (_, _) => '/splash',
      ),
      GoRoute(
        path: '/splash',
        builder: (_, _) => const SplashScreen(),
      ),
      GoRoute(
        path: '/welcome',
        builder: (_, _) => const OnboardingScreen(),
      ),
      GoRoute(
        path: '/name-entry',
        builder: (_, _) => const NameEntryScreen(),
      ),
      GoRoute(
        path: '/selfie',
        builder: (_, state) => SelfieRegistrationScreen(
          isRetake: state.uri.queryParameters['retake'] == 'true',
        ),
      ),
      GoRoute(
        path: '/scan',
        builder: (_, state) => DeviceScanScreen(
          fromInsideApp: state.uri.queryParameters['fromApp'] == 'true',
        ),
      ),

      // Admin authentication & strictly separated 5-tab Admin Shell
      GoRoute(
        path: '/admin/login',
        builder: (_, _) => const AdminLoginScreen(),
      ),
      GoRoute(
        path: '/admin/change-password',
        builder: (_, _) => const AdminForcePasswordChangeScreen(),
      ),
      ShellRoute(
        builder: (context, state, child) {
          return _AdminShell(location: state.uri.path, child: child);
        },
        routes: [
          GoRoute(
            path: '/admin/dashboard',
            builder: (_, _) => const AdminDashboardScreen(),
          ),
          GoRoute(
            path: '/admin/photos',
            builder: (_, _) => const AdminManagePhotosScreen(),
          ),
          GoRoute(
            path: '/admin/categories',
            builder: (_, _) => const AdminCategoriesScreen(),
          ),
          GoRoute(
            path: '/admin/content',
            builder: (_, _) => const AdminContentScreen(),
          ),
          GoRoute(
            path: '/admin/settings',
            builder: (_, _) => const AdminSettingsScreen(),
          ),
        ],
      ),

      // Strictly separated 5-tab User Shell
      ShellRoute(
        builder: (context, state, child) {
          return _MainShell(
            location: state.uri.path,
            child: child,
          );
        },
        routes: [
          GoRoute(
            path: '/home',
            builder: (_, _) => const HomeScreen(),
          ),
          GoRoute(
            path: '/my-photos',
            builder: (_, _) => const MyPhotosScreen(),
          ),
          GoRoute(
            path: '/insights',
            builder: (_, _) => const AiInsightsScreen(),
          ),
          GoRoute(
            path: '/create-video',
            builder: (_, state) => CreateVideoScreen(
              preselectedOccasion: state.uri.queryParameters['occasion'],
            ),
          ),
          GoRoute(
            path: '/profile',
            builder: (_, _) => const ProfileScreen(),
          ),
        ],
      ),
      GoRoute(
        path: '/photo-viewer',
        builder: (_, state) {
          final args = state.extra as Map<String, dynamic>?;
          final photos =
              (args?['photos'] as List<ScannedPhotoModel>?) ?? const [];
          final initialIndex = (args?['initialIndex'] as int?) ?? 0;
          return PhotoViewerScreen(
            photos: photos,
            initialIndex: initialIndex,
          );
        },
      ),
    ],
  );
});

class _MainShell extends StatelessWidget {
  final String location;
  final Widget child;

  const _MainShell({required this.location, required this.child});

  int get _currentIndex {
    if (location.startsWith('/my-photos')) return 1;
    if (location.startsWith('/insights')) return 2;
    if (location.startsWith('/create-video')) return 3;
    if (location.startsWith('/profile')) return 4;
    return 0;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBody: true,
      body: child,
      bottomNavigationBar: AppBottomNav(
        currentIndex: _currentIndex,
        onTap: (index) {
          switch (index) {
            case 0:
              context.go('/home');
              break;
            case 1:
              context.go('/my-photos');
              break;
            case 2:
              context.go('/insights');
              break;
            case 3:
              context.go('/create-video');
              break;
            case 4:
              context.go('/profile');
              break;
          }
        },
      ),
    );
  }
}

class _AdminShell extends StatelessWidget {
  final String location;
  final Widget child;

  const _AdminShell({required this.location, required this.child});

  int get _currentIndex {
    if (location.startsWith('/admin/photos')) return 1;
    if (location.startsWith('/admin/categories')) return 2;
    if (location.startsWith('/admin/content')) return 3;
    if (location.startsWith('/admin/settings')) return 4;
    return 0;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBody: true,
      body: child,
      bottomNavigationBar: AdminBottomNav(
        currentIndex: _currentIndex,
        onTap: (index) {
          switch (index) {
            case 0:
              context.go('/admin/dashboard');
              break;
            case 1:
              context.go('/admin/photos');
              break;
            case 2:
              context.go('/admin/categories');
              break;
            case 3:
              context.go('/admin/content');
              break;
            case 4:
              context.go('/admin/settings');
              break;
          }
        },
      ),
    );
  }
}
