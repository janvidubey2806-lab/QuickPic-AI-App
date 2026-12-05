import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gal/gal.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_spacing.dart';
import '../../core/utils/formatters.dart';
import '../../models/scanned_photo_model.dart';
import '../../providers/app_state_provider.dart';
import '../../providers/core_providers.dart';
import '../../shared/widgets/smart_image.dart';

class PhotoViewerScreen extends ConsumerStatefulWidget {
  final List<ScannedPhotoModel> photos;
  final int initialIndex;

  const PhotoViewerScreen({
    super.key,
    required this.photos,
    required this.initialIndex,
  });

  @override
  ConsumerState<PhotoViewerScreen> createState() => _PhotoViewerScreenState();
}

class _PhotoViewerScreenState extends ConsumerState<PhotoViewerScreen> {
  late PageController _pageCtrl;
  late List<ScannedPhotoModel> _items;
  late int _index;

  @override
  void initState() {
    super.initState();
    _items = List<ScannedPhotoModel>.from(widget.photos);
    _index = widget.initialIndex.clamp(
      0,
      _items.isEmpty ? 0 : _items.length - 1,
    );
    _pageCtrl = PageController(initialPage: _index);
  }

  @override
  void dispose() {
    _pageCtrl.dispose();
    super.dispose();
  }

  Future<void> _toggleFavorite() async {
    final current = _items[_index];
    final nextVal = !current.isFavorited;
    await ref.read(localDbServiceProvider).toggleFavorite(current.id, nextVal);
    setState(() {
      _items[_index] = current.copyWith(isFavorited: nextVal);
    });
    ref.invalidate(myPhotosProvider);
    await ref.read(userSessionProvider.notifier).refreshStats();
  }

  Future<void> _rejectMatch() async {
    final current = _items[_index];
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Not Your Face?'),
        content: const Text(
          'This removes the photo from My Photos and remembers your feedback so future scans do not match it again. The original file stays safely in your phone gallery.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove Match'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await ref.read(localDbServiceProvider).rejectMatch(current.id);
    ref.invalidate(myPhotosProvider);
    ref.invalidate(occasionSummariesProvider);
    await ref.read(userSessionProvider.notifier).refreshStats();

    if (!mounted) return;
    setState(() {
      _items.removeAt(_index);
      if (_index >= _items.length && _items.isNotEmpty) {
        _index = _items.length - 1;
      }
    });
    if (_items.isEmpty) {
      context.pop();
    }
  }

  Future<void> _changeOccasion() async {
    final current = _items[_index];
    final picked = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Correct Photo Occasion',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 6),
              const Text(
                'Override the on-device AI label for this photo.',
                style: TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: AppStrings.occasionCategories.map((cat) {
                  return ChoiceChip(
                    label: Text(cat),
                    selected: current.effectiveOccasion == cat,
                    onSelected: (_) => Navigator.pop(ctx, cat),
                  );
                }).toList(),
              ),
            ],
          ),
        ),
      ),
    );

    if (picked == null || !mounted) return;
    await ref.read(localDbServiceProvider).updateUserOccasion(current.id, picked);
    setState(() {
      _items[_index] = current.copyWith(userCorrectedOccasion: picked);
    });
    ref.invalidate(myPhotosProvider);
    ref.invalidate(occasionSummariesProvider);
  }

  Future<void> _saveCopy() async {
    final current = _items[_index];
    try {
      await Gal.putImage(current.filePath, album: 'QuickPic AI');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Saved copy to Gallery → QuickPic AI')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save copy: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_items.isEmpty) {
      return const Scaffold(
        body: Center(child: Text('No photos to display.')),
      );
    }
    final photo = _items[_index];

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black87,
        foregroundColor: Colors.white,
        title: Text(
          DateFormatter.formatShortDate(photo.takenAt),
          style: const TextStyle(color: Colors.white, fontSize: 15),
        ),
        actions: [
          IconButton(
            tooltip: 'Favorite',
            icon: Icon(
              photo.isFavorited
                  ? Icons.favorite_rounded
                  : Icons.favorite_border_rounded,
              color: photo.isFavorited ? Colors.redAccent : Colors.white,
            ),
            onPressed: _toggleFavorite,
          ),
          IconButton(
            tooltip: 'Share',
            icon: const Icon(Icons.share_rounded),
            onPressed: () => Share.shareXFiles([XFile(photo.filePath)]),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: PageView.builder(
              controller: _pageCtrl,
              itemCount: _items.length,
              onPageChanged: (i) => setState(() => _index = i),
              itemBuilder: (_, idx) => InteractiveViewer(
                minScale: 0.8,
                maxScale: 4.0,
                child: Center(
                  child: SmartImage(
                    source: _items[idx].filePath,
                    fit: BoxFit.contain,
                  ),
                ),
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
            color: Colors.black87,
            child: SafeArea(
              top: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      if (photo.bestSimilarity != null)
                        _Badge(
                          icon: Icons.face_retouching_natural,
                          text:
                              'Match ${(photo.bestSimilarity! * 100).round()}%',
                          color: AppColors.success,
                        ),
                      _Badge(
                        icon: Icons.auto_awesome_rounded,
                        text:
                            '${photo.effectiveOccasion} (${(photo.occasionConfidence * 100).round()}%)',
                        color: AppColors.electricBlueLight,
                      ),
                      if (photo.faceCount > 1)
                        _Badge(
                          icon: Icons.groups_outlined,
                          text: '${photo.faceCount} faces',
                          color: AppColors.info,
                        ),
                    ],
                  ),
                  if (photo.labels.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      'AI Tags: ${photo.labels.join(', ')}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          const TextStyle(color: Colors.white70, fontSize: 11.5),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: const BorderSide(color: Colors.white24),
                          ),
                          onPressed: _changeOccasion,
                          icon: const Icon(Icons.edit_outlined, size: 17),
                          label: const Text('Occasion'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: const BorderSide(color: Colors.white24),
                          ),
                          onPressed: _saveCopy,
                          icon: const Icon(Icons.download_rounded, size: 17),
                          label: const Text('Save'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.orangeAccent,
                            side: const BorderSide(color: Colors.orangeAccent),
                          ),
                          onPressed: _rejectMatch,
                          icon: const Icon(Icons.person_off_outlined, size: 17),
                          label: const Text('Not Me'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  final IconData icon;
  final String text;
  final Color color;

  const _Badge({
    required this.icon,
    required this.text,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.2),
        borderRadius: BorderRadius.circular(AppSpacing.radiusFull),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 5),
          Text(
            text,
            style: TextStyle(
              color: color,
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}
