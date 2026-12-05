import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:gal/gal.dart';
import 'package:go_router/go_router.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_spacing.dart';
import '../../models/scanned_photo_model.dart';
import '../../providers/admin_provider.dart';
import '../../providers/app_state_provider.dart';
import '../../providers/core_providers.dart';
import '../../shared/widgets/empty_and_error_widgets.dart';
import '../../shared/widgets/matched_video_player_dialog.dart';
import '../../shared/widgets/photo_card.dart';

class MyPhotosScreen extends ConsumerStatefulWidget {
  const MyPhotosScreen({super.key});

  @override
  ConsumerState<MyPhotosScreen> createState() => _MyPhotosScreenState();
}

class _MyPhotosScreenState extends ConsumerState<MyPhotosScreen> {
  final Set<String> _selectedIds = {};
  bool _syncing = false;

  bool get _selectionMode => _selectedIds.isNotEmpty;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncFromServer(silent: true);
    });
  }

  Future<void> _syncFromServer({bool silent = false}) async {
    if (_syncing) return;
    setState(() => _syncing = true);
    try {
      final count =
          await ref.read(userSessionProvider.notifier).syncCloudAndMatch();
      if (!mounted) return;
      ref.invalidate(myPhotosProvider);
      ref.invalidate(occasionSummariesProvider);
      if (!silent) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              count > 0
                  ? 'Synced $count new photo(s)/video(s) and updated matches!'
                  : 'Up to date with Admin uploads.',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted && !silent) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Sync failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  void _toggleSelection(String id) {
    setState(() {
      if (_selectedIds.contains(id)) {
        _selectedIds.remove(id);
      } else {
        _selectedIds.add(id);
      }
    });
  }

  Future<void> _rejectSelected(List<ScannedPhotoModel> allPhotos) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remove ${_selectedIds.length} incorrect match(es)?'),
        content: const Text(
          'Removed photos will be hidden from My Photos and marked so future scans do not add them again. Original files on your phone are never deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Not Me — Remove'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;
    final db = ref.read(localDbServiceProvider);
    for (final id in _selectedIds) {
      await db.rejectMatch(id);
    }
    setState(() => _selectedIds.clear());
    ref.invalidate(myPhotosProvider);
    ref.invalidate(occasionSummariesProvider);
    await ref.read(userSessionProvider.notifier).refreshStats();
  }

  Future<void> _exportSelected(List<ScannedPhotoModel> allPhotos) async {
    final targets =
        allPhotos.where((p) => _selectedIds.contains(p.id)).toList();
    int saved = 0;
    for (final photo in targets) {
      try {
        if (photo.isVideo) {
          await Gal.putVideo(photo.filePath, album: 'QuickPic AI');
        } else {
          await Gal.putImage(photo.filePath, album: 'QuickPic AI');
        }
        saved++;
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() => _selectedIds.clear());
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Saved $saved photo(s) to Gallery → QuickPic AI')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final filter = ref.watch(myPhotosFilterProvider);
    final photosAsync = ref.watch(myPhotosProvider);
    final adminCats = ref.watch(adminCategoriesProvider).valueOrNull ?? const [];

    final occasionSet = <String>{
      'All',
      'Videos',
      ...adminCats.map((c) => c.name),
      ...AppStrings.occasionCategories,
    };
    final occasions = occasionSet.toList(growable: false);

    return Scaffold(
      appBar: AppBar(
        title: _selectionMode
            ? Text('${_selectedIds.length} Selected')
            : const Text('My Photos'),
        actions: [
          if (_selectionMode) ...[
            IconButton(
              tooltip: 'Clear Selection',
              icon: const Icon(Icons.close_rounded),
              onPressed: () => setState(() => _selectedIds.clear()),
            ),
          ] else ...[
            IconButton(
              tooltip: filter.favoritesOnly
                  ? 'Showing Favorites'
                  : 'Show Favorites Only',
              icon: Icon(
                filter.favoritesOnly
                    ? Icons.favorite_rounded
                    : Icons.favorite_border_rounded,
                color: filter.favoritesOnly ? AppColors.error : null,
              ),
              onPressed: () =>
                  ref.read(myPhotosFilterProvider.notifier).state =
                      filter.copyWith(favoritesOnly: !filter.favoritesOnly),
            ),
            IconButton(
              tooltip: filter.newestFirst ? 'Newest First' : 'Oldest First',
              icon: const Icon(Icons.swap_vert_rounded),
              onPressed: () =>
                  ref.read(myPhotosFilterProvider.notifier).state =
                      filter.copyWith(newestFirst: !filter.newestFirst),
            ),
            IconButton(
              tooltip: 'Sync Admin Photos & Videos',
              icon: _syncing
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.cloud_sync_rounded),
              onPressed: _syncing ? null : _syncFromServer,
            ),
          ],
        ],
      ),
      body: Column(
        children: [
          SizedBox(
            height: 46,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              scrollDirection: Axis.horizontal,
              itemCount: occasions.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, idx) {
                final cat = occasions[idx];
                final selected = filter.occasion == cat;
                return ChoiceChip(
                  label: Text(cat),
                  selected: selected,
                  onSelected: (_) {
                    ref.read(myPhotosFilterProvider.notifier).state =
                        filter.copyWith(occasion: cat);
                  },
                );
              },
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: photosAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (err, _) => ErrorRetryWidget(
                message: err.toString(),
                onRetry: () => ref.invalidate(myPhotosProvider),
              ),
              data: (photos) {
                if (photos.isEmpty) {
                  return EmptyStateWidget(
                    icon: Icons.face_retouching_off_outlined,
                    title: 'No Matching Photos Found',
                    subtitle: filter.occasion == 'All' && !filter.favoritesOnly
                        ? 'Tap Sync below to fetch Admin-uploaded photos & videos, or adjust Face Match Sensitivity in Profile.'
                        : 'Try clearing the "${filter.occasion}" filter or favorites filter.',
                    actionLabel: _syncing ? 'Syncing...' : 'Sync Photos & Videos',
                    onAction: _syncing ? () {} : _syncFromServer,
                  );
                }

                return Column(
                  children: [
                    if (_selectionMode)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                        child: Row(
                          children: [
                            Expanded(
                              child: FilledButton.icon(
                                onPressed: () => _exportSelected(photos),
                                icon: const Icon(Icons.save_alt_rounded,
                                    size: 18),
                                label: const Text('Save Copy'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: () => _rejectSelected(photos),
                                icon: const Icon(Icons.person_off_outlined,
                                    size: 18),
                                label: const Text('Not Me'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    Expanded(
                      child: RefreshIndicator(
                        onRefresh: () async => ref.invalidate(myPhotosProvider),
                        child: MasonryGridView.count(
                          padding: const EdgeInsets.fromLTRB(14, 4, 14, 110),
                          crossAxisCount: 2,
                          mainAxisSpacing: 10,
                          crossAxisSpacing: 10,
                          itemCount: photos.length,
                          itemBuilder: (context, idx) {
                            final photo = photos[idx];
                            final selected = _selectedIds.contains(photo.id);
                            return PhotoCard(
                              photo: photo,
                              selected: selected,
                              selectionMode: _selectionMode,
                              onLongPress: () => _toggleSelection(photo.id),
                              onTap: () {
                                if (_selectionMode) {
                                  _toggleSelection(photo.id);
                                  return;
                                }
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
                              onFavoriteTap: () async {
                                await ref
                                    .read(localDbServiceProvider)
                                    .toggleFavorite(
                                        photo.id, !photo.isFavorited);
                                ref.invalidate(myPhotosProvider);
                                await ref
                                    .read(userSessionProvider.notifier)
                                    .refreshStats();
                              },
                            );
                          },
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
