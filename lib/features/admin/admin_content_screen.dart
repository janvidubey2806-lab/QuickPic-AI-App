import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/constants/app_colors.dart';
import '../../models/admin_models.dart';
import '../../models/music_recommendation_model.dart';
import '../../providers/admin_provider.dart';
import '../../providers/core_providers.dart';

class AdminContentScreen extends ConsumerStatefulWidget {
  const AdminContentScreen({super.key});

  @override
  ConsumerState<AdminContentScreen> createState() => _AdminContentScreenState();
}

class _AdminContentScreenState extends ConsumerState<AdminContentScreen> {
  String? _playingId;

  Future<void> _editMusicDialog(MusicTrackModel track) async {
    final titleCtrl = TextEditingController(text: track.title);
    final artistCtrl = TextEditingController(text: track.artist);
    final langCtrl = TextEditingController(text: track.language);
    final moodCtrl = TextEditingController(text: track.mood);
    final occCtrl = TextEditingController(text: track.occasions.join(', '));
    final descCtrl = TextEditingController(text: track.description);

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Edit Music Metadata'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: titleCtrl,
                decoration: const InputDecoration(labelText: 'Song Title'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: artistCtrl,
                decoration: const InputDecoration(labelText: 'Artist / Studio'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: langCtrl,
                decoration: const InputDecoration(labelText: 'Language / Style'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: moodCtrl,
                decoration: const InputDecoration(labelText: 'Mood'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: occCtrl,
                decoration: const InputDecoration(
                  labelText: 'Occasions (comma separated)',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: descCtrl,
                decoration: const InputDecoration(labelText: 'Recommendation Reason'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (ok != true || !mounted) return;
    final occasions = occCtrl.text
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    await ref.read(localDbServiceProvider).updateMusicMetadata(
          track.copyWith(
            title: titleCtrl.text.trim(),
            artist: artistCtrl.text.trim(),
            language: langCtrl.text.trim(),
            mood: moodCtrl.text.trim(),
            occasions: occasions.isEmpty ? track.occasions : occasions,
            description: descCtrl.text.trim(),
          ),
        );
    invalidateAllPhotoAndAdminProviders(ref);
  }

  Future<void> _editDescriptionDialog(ManagedPhotoModel photo) async {
    final ctrl = TextEditingController(text: photo.description);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(photo.title),
        content: TextField(
          controller: ctrl,
          maxLines: 3,
          decoration: const InputDecoration(labelText: 'Photo Description / Caption'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(localDbServiceProvider).updateManagedPhoto(
          photo.copyWith(description: ctrl.text.trim()),
        );
    invalidateAllPhotoAndAdminProviders(ref);
  }

  @override
  Widget build(BuildContext context) {
    final musicAsync = ref.watch(adminMusicMetadataProvider);
    final photosAsync = ref.watch(adminManagedPhotosProvider);
    final musicService = ref.watch(musicCatalogServiceProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Content Management')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 110),
        children: [
          Text(
            'Bundled Offline Music Metadata',
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 4),
          Text(
            'Customize track titles, moods, languages, and occasion mappings shown in AI Insights.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 10),
          musicAsync.when(
            loading: () => const LinearProgressIndicator(),
            error: (e, _) => Text('Error: $e'),
            data: (tracks) => Column(
              children: tracks.map((track) {
                final playing = _playingId == track.id;
                return Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: ListTile(
                    leading: IconButton(
                      icon: Icon(
                        playing
                            ? Icons.pause_circle_filled_rounded
                            : Icons.play_circle_outline_rounded,
                        color: AppColors.electricBlue,
                      ),
                      onPressed: () async {
                        await musicService.togglePreview(track);
                        setState(() {
                          _playingId = musicService.currentlyPlayingId;
                        });
                      },
                    ),
                    title: Text(
                      track.title,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: Text(
                      '${track.artist} • ${track.language} • ${track.mood}\nOccasions: ${track.occasions.join(', ')}',
                    ),
                    isThreeLine: true,
                    trailing: IconButton(
                      tooltip: 'Edit Metadata',
                      icon: const Icon(Icons.edit_outlined),
                      onPressed: () => _editMusicDialog(track),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 18),
          Text(
            'Photo Descriptions & AI Tags',
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          photosAsync.when(
            loading: () => const CircularProgressIndicator(),
            error: (e, _) => Text('Error: $e'),
            data: (photos) {
              if (photos.isEmpty) {
                return const Card(
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('No managed photos uploaded yet.'),
                  ),
                );
              }
              return Column(
                children: photos.take(25).map((photo) {
                  return Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      title: Text(photo.title),
                      subtitle: Text(
                        'Category: ${photo.categoryName} | AI: ${photo.aiOccasion} (${(photo.aiConfidence * 100).round()}%)\n${photo.description.isEmpty ? 'No description set' : photo.description}',
                      ),
                      isThreeLine: true,
                      trailing: IconButton(
                        icon: const Icon(Icons.edit_note_rounded),
                        onPressed: () => _editDescriptionDialog(photo),
                      ),
                    ),
                  );
                }).toList(),
              );
            },
          ),
        ],
      ),
    );
  }
}
