import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_spacing.dart';
import '../../models/music_recommendation_model.dart';
import '../../models/occasion_summary_model.dart';
import '../../providers/admin_provider.dart';
import '../../providers/app_state_provider.dart';
import '../../providers/core_providers.dart';
import '../../shared/widgets/empty_and_error_widgets.dart';
import '../../shared/widgets/smart_image.dart';

class AiInsightsScreen extends ConsumerStatefulWidget {
  const AiInsightsScreen({super.key});

  @override
  ConsumerState<AiInsightsScreen> createState() => _AiInsightsScreenState();
}

class _AiInsightsScreenState extends ConsumerState<AiInsightsScreen> {
  String? _playingId;

  Future<void> _toggleTrack(MusicTrackModel track) async {
    final music = ref.read(musicCatalogServiceProvider);
    await music.togglePreview(track);
    setState(() {
      _playingId = music.currentlyPlayingId;
    });
  }

  @override
  Widget build(BuildContext context) {
    final summariesAsync = ref.watch(occasionSummariesProvider);
    final musicService = ref.watch(musicCatalogServiceProvider);
    final customCatalog =
        ref.watch(adminMusicMetadataProvider).valueOrNull;

    return Scaffold(
      appBar: AppBar(
        title: const Text('AI Insights'),
        actions: [
          IconButton(
            tooltip: 'Refresh Insights',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () {
              ref.invalidate(occasionSummariesProvider);
              ref.invalidate(adminMusicMetadataProvider);
            },
          ),
        ],
      ),
      body: summariesAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => ErrorRetryWidget(
          message: err.toString(),
          onRetry: () => ref.invalidate(occasionSummariesProvider),
        ),
        data: (summaries) {
          final topOccasion =
              summaries.isNotEmpty ? summaries.first.occasion : 'General';
          final recommendedTracks = musicService.recommendForOccasion(
            topOccasion,
            customCatalog: customCatalog,
          );

          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 110),
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  gradient: AppColors.navyGradient,
                  borderRadius: BorderRadius.circular(AppSpacing.radiusLg),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        Icon(Icons.auto_awesome_rounded,
                            color: Colors.amberAccent, size: 20),
                        SizedBox(width: 8),
                        Text(
                          'On-Device Occasion Intelligence',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                            fontSize: 16,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Classifies your matched photos locally using ML Kit scene labels. You can manually correct any photo\'s occasion in the full-screen viewer.',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.84),
                        fontSize: 12.5,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              if (summaries.isEmpty) ...[
                const EmptyStateWidget(
                  icon: Icons.analytics_outlined,
                  title: 'No Occasion Insights Yet',
                  subtitle:
                      'Scan your device photos first so on-device AI can analyze scenes and group occasions.',
                ),
              ] else ...[
                Text(
                  'Detected Occasions',
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 10),
                ...summaries.map((item) => _OccasionCard(summary: item)),
              ],
              const SizedBox(height: 22),
              Text(
                'Smart Offline Music Recommendations',
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 4),
              Text(
                summaries.isNotEmpty
                    ? 'Tailored for your top "$topOccasion" memories — 100% bundled offline audio.'
                    : 'Royalty-free soundtracks bundled inside QuickPic AI.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 10),
              ...recommendedTracks.map((track) {
                final isPlaying = _playingId == track.id;
                return Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor:
                          AppColors.electricBlue.withValues(alpha: 0.14),
                      child: Icon(
                        isPlaying
                            ? Icons.graphic_eq_rounded
                            : Icons.music_note_rounded,
                        color: AppColors.electricBlue,
                      ),
                    ),
                    title: Text(
                      track.title,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: Text(
                      '${track.artist} • ${track.language} • ${track.mood} • ${track.formattedDuration}\n${track.description}',
                    ),
                    isThreeLine: true,
                    trailing: IconButton.filledTonal(
                      icon: Icon(
                        isPlaying
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                      ),
                      onPressed: () => _toggleTrack(track),
                    ),
                  ),
                );
              }),
            ],
          );
        },
      ),
    );
  }
}

class _OccasionCard extends StatelessWidget {
  final OccasionSummaryModel summary;

  const _OccasionCard({required this.summary});

  @override
  Widget build(BuildContext context) {
    final pct = (summary.averageConfidence * 100).round();
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  summary.occasion,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 16,
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppColors.electricBlue.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    '${summary.matchedPhotoCount} photo(s)',
                    style: const TextStyle(
                      color: AppColors.electricBlue,
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                const Text('Avg confidence: ', style: TextStyle(fontSize: 12)),
                Expanded(
                  child: LinearProgressIndicator(
                    value: summary.averageConfidence.clamp(0.0, 1.0),
                    minHeight: 6,
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '$pct%',
                  style: const TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w700),
                ),
              ],
            ),
            if (summary.topLabels.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: summary.topLabels
                    .map(
                      (lbl) => Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: AppColors.lightSurfaceElevated,
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Text(
                          lbl,
                          style: const TextStyle(
                              fontSize: 11, color: AppColors.lightTextSecondary),
                        ),
                      ),
                    )
                    .toList(),
              ),
            ],
            if (summary.samplePhotoPaths.isNotEmpty) ...[
              const SizedBox(height: 10),
              SizedBox(
                height: 62,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: summary.samplePhotoPaths.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (_, idx) => SizedBox(
                    width: 62,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: SmartImage(
                        source: summary.samplePhotoPaths[idx],
                        cacheWidth: 160,
                      ),
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () => context
                    .go('/create-video?occasion=${Uri.encodeComponent(summary.occasion)}'),
                icon: const Icon(Icons.movie_creation_outlined, size: 18),
                label: Text('Create ${summary.occasion} Video'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
