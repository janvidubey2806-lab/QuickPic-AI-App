import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_spacing.dart';
import '../../models/scan_progress_model.dart';
import '../../providers/app_state_provider.dart';
import '../../shared/widgets/matched_video_player_dialog.dart';
import '../../shared/widgets/quickpic_logo.dart';
import '../../shared/widgets/smart_image.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      try {
        await ref.read(userSessionProvider.notifier).syncCloudAndMatch();
        if (mounted) {
          ref.invalidate(myPhotosProvider);
          ref.invalidate(occasionSummariesProvider);
        }
      } catch (_) {}
    });
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(userSessionProvider);
    final scan = ref.watch(scanControllerProvider);
    final photosAsync = ref.watch(myPhotosProvider);
    final name = session.profile?.displayName ?? 'Friend';
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      backgroundColor:
          isDark ? const Color(0xFF07151C) : const Color(0xFFEDF6F9),
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 110),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // ── Top Brand Row ──
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const QuickPicLogo(size: 38, showText: true),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 11, vertical: 6),
                          decoration: BoxDecoration(
                            color: AppColors.success.withValues(alpha: 0.14),
                            borderRadius:
                                BorderRadius.circular(AppSpacing.radiusFull),
                            border: Border.all(
                              color: AppColors.success.withValues(alpha: 0.30),
                            ),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.verified_user_rounded,
                                  size: 14, color: AppColors.success),
                              SizedBox(width: 5),
                              Text(
                                '100% Offline',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.success,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // ── Hero Command Center Card ──
                    Container(
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [
                            Color(0xFF0F766E),
                            Color(0xFF0369A1),
                            Color(0xFF1E40AF),
                          ],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.circular(26),
                        boxShadow: [
                          BoxShadow(
                            color: AppColors.indigoAccent.withValues(alpha: 0.32),
                            blurRadius: 26,
                            offset: const Offset(0, 14),
                          ),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 9, vertical: 4),
                                      decoration: BoxDecoration(
                                        color:
                                            Colors.white.withValues(alpha: 0.15),
                                        borderRadius: BorderRadius.circular(99),
                                      ),
                                      child: Text(
                                        session.hasFaceProfile
                                            ? '● Buffalo_SC Face AI Active'
                                            : '○ Tap Camera to Setup AI',
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 10),
                                    Text(
                                      'Welcome back, $name',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 22,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: -0.3,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      session.hasFaceProfile
                                          ? 'Find yourself in solo & group photos across albums.'
                                          : 'Take a selfie to unlock instant face recognition.',
                                      style: TextStyle(
                                        color:
                                            Colors.white.withValues(alpha: 0.85),
                                        fontSize: 12.5,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 12),
                              GestureDetector(
                                onTap: () =>
                                    context.push('/selfie?retake=true'),
                                child: Container(
                                  padding: const EdgeInsets.all(3),
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color:
                                          Colors.white.withValues(alpha: 0.75),
                                      width: 2.2,
                                    ),
                                  ),
                                  child: CircleAvatar(
                                    radius: 31,
                                    backgroundColor:
                                        Colors.white.withValues(alpha: 0.18),
                                    backgroundImage:
                                        session.profile?.selfiePath != null &&
                                                File(session
                                                        .profile!.selfiePath!)
                                                    .existsSync()
                                            ? FileImage(
                                                File(session
                                                    .profile!.selfiePath!),
                                              )
                                            : null,
                                    child: session.profile?.selfiePath == null
                                        ? const Icon(Icons.camera_front_rounded,
                                            color: Colors.white, size: 28)
                                        : null,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 18),

                          // Inline Glass Metrics Strip
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 10),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.16),
                              ),
                            ),
                            child: Row(
                              children: [
                                _HeroMetricPill(
                                  label: 'Matches',
                                  value: '${session.matchedCount}',
                                  onTap: () => context.go('/my-photos'),
                                ),
                                _HeroDivider(),
                                _HeroMetricPill(
                                  label: 'Indexed',
                                  value: '${session.scannedCount}',
                                  onTap: () => context.push('/scan?fromApp=true'),
                                ),
                                _HeroDivider(),
                                _HeroMetricPill(
                                  label: 'Favorites',
                                  value: '${session.favoritesCount}',
                                  onTap: () => context.go('/my-photos'),
                                ),
                                _HeroDivider(),
                                _HeroMetricPill(
                                  label: 'Videos',
                                  value: '${session.videosCount}',
                                  onTap: () => context.go('/create-video'),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 14),

                          // Primary White CTA inside Hero
                          SizedBox(
                            width: double.infinity,
                            child: FilledButton.icon(
                              style: FilledButton.styleFrom(
                                backgroundColor: Colors.white,
                                foregroundColor: const Color(0xFF0F172A),
                                padding:
                                    const EdgeInsets.symmetric(vertical: 14),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                              ),
                              onPressed: () =>
                                  context.push('/selfie?retake=true'),
                              icon: const Icon(
                                Icons.face_retouching_natural_rounded,
                                size: 20,
                              ),
                              label: Text(
                                session.hasFaceProfile
                                    ? 'Take Selfie & Search Faces'
                                    : 'Register Selfie & Find Photos',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 14.5,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 18),

                    // ── 2-Column Studio Tools Row ──
                    Row(
                      children: [
                        Expanded(
                          child: _ToolTile(
                            icon: Icons.auto_awesome_rounded,
                            label: 'AI Insights',
                            color: AppColors.violetAccent,
                            isDark: isDark,
                            onTap: () => context.go('/insights'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _ToolTile(
                            icon: Icons.movie_creation_rounded,
                            label: 'Create Video',
                            color: AppColors.success,
                            isDark: isDark,
                            onTap: () => context.go('/create-video'),
                          ),
                        ),
                      ],
                    ),

                    if (scan.status == ScanStatus.scanning ||
                        scan.status == ScanStatus.paused) ...[
                      const SizedBox(height: 12),
                      LinearProgressIndicator(
                        value: scan.totalDiscovered > 0 ? scan.progress : null,
                        minHeight: 6,
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ],
                    const SizedBox(height: 22),

                    // ── Recent Matches Showcase ──
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Your Matched Photos',
                          style: Theme.of(context)
                              .textTheme
                              .titleMedium
                              ?.copyWith(fontWeight: FontWeight.w800),
                        ),
                        TextButton.icon(
                          onPressed: () => context.go('/my-photos'),
                          icon: const Icon(Icons.arrow_forward_rounded,
                              size: 16),
                          label: const Text('See All'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    photosAsync.when(
                      loading: () => const SizedBox(
                        height: 160,
                        child: Center(child: CircularProgressIndicator()),
                      ),
                      error: (err, _) => Text('Error loading matches: $err'),
                      data: (photos) {
                        if (photos.isEmpty) {
                          return Container(
                            padding: const EdgeInsets.all(22),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? AppColors.darkSurface
                                  : AppColors.lightSurface,
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: isDark
                                    ? AppColors.darkBorder
                                    : AppColors.lightBorder,
                              ),
                            ),
                            child: Column(
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(14),
                                  decoration: BoxDecoration(
                                    color: AppColors.electricBlue
                                        .withValues(alpha: 0.12),
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(
                                    Icons.photo_filter_outlined,
                                    size: 34,
                                    color: AppColors.electricBlue,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                const Text(
                                  'No matched photos yet',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 15,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                const Text(
                                  'Take a selfie above to find your matched photos & video clips.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(fontSize: 12.5),
                                ),
                              ],
                            ),
                          );
                        }
                        final preview = photos.take(10).toList();
                        return SizedBox(
                          height: 174,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemCount: preview.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(width: 12),
                            itemBuilder: (context, idx) {
                              final photo = preview[idx];
                              final simPct = photo.bestSimilarity != null
                                  ? '${(photo.bestSimilarity! * 100).round().clamp(1, 99)}%'
                                  : null;
                              return GestureDetector(
                                onTap: () {
                                  if (photo.isVideo) {
                                    MatchedVideoPlayerDialog.show(context, photo);
                                    return;
                                  }
                                  context.push(
                                    '/photo-viewer',
                                    extra: {
                                      'photos': photos,
                                      'initialIndex': idx,
                                    },
                                  );
                                },
                                child: SizedBox(
                                  width: 134,
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(18),
                                    child: Stack(
                                      fit: StackFit.expand,
                                      children: [
                                        SmartImage(
                                          source: photo.displayPath,
                                          cacheWidth: 340,
                                        ),
                                        if (photo.isVideo)
                                          Center(
                                            child: Container(
                                              padding: const EdgeInsets.all(8),
                                              decoration: BoxDecoration(
                                                color: Colors.black
                                                    .withValues(alpha: 0.55),
                                                shape: BoxShape.circle,
                                              ),
                                              child: const Icon(
                                                Icons.play_arrow_rounded,
                                                color: Colors.white,
                                                size: 24,
                                              ),
                                            ),
                                          ),
                                        Positioned.fill(
                                          child: DecoratedBox(
                                            decoration: BoxDecoration(
                                              gradient: LinearGradient(
                                                begin: Alignment.topCenter,
                                                end: Alignment.bottomCenter,
                                                colors: [
                                                  Colors.transparent,
                                                  Colors.black
                                                      .withValues(alpha: 0.65),
                                                ],
                                                stops: const [0.55, 1.0],
                                              ),
                                            ),
                                          ),
                                        ),
                                        if (simPct != null)
                                          Positioned(
                                            top: 8,
                                            right: 8,
                                            child: Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 7,
                                                      vertical: 3),
                                              decoration: BoxDecoration(
                                                color: AppColors.success
                                                    .withValues(alpha: 0.90),
                                                borderRadius:
                                                    BorderRadius.circular(99),
                                              ),
                                              child: Text(
                                                simPct,
                                                style: const TextStyle(
                                                  color: Colors.white,
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.w800,
                                                ),
                                              ),
                                            ),
                                          ),
                                        Positioned(
                                          bottom: 8,
                                          left: 8,
                                          right: 8,
                                          child: Text(
                                            photo.effectiveOccasion,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HeroMetricPill extends StatelessWidget {
  final String label;
  final String value;
  final VoidCallback onTap;

  const _HeroMetricPill({
    required this.label,
    required this.value,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Column(
            children: [
              Text(
                value,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 17,
                  fontWeight: FontWeight.w900,
                ),
              ),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.78),
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HeroDivider extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      width: 1,
      height: 26,
      color: Colors.white.withValues(alpha: 0.18),
    );
  }
}

class _ToolTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final bool isDark;
  final VoidCallback onTap;

  const _ToolTile({
    required this.icon,
    required this.label,
    required this.color,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurface : AppColors.lightSurface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: color.withValues(alpha: 0.25),
        ),
        boxShadow: [
          BoxShadow(
            color: color.withValues(alpha: isDark ? 0.08 : 0.06),
            blurRadius: 12,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.14),
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, color: color, size: 22),
              ),
              const SizedBox(height: 8),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
