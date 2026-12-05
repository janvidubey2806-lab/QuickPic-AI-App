import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_spacing.dart';
import '../../models/admin_models.dart';
import '../../providers/admin_provider.dart';
import '../../providers/core_providers.dart';
import '../../shared/widgets/empty_and_error_widgets.dart';
import '../../shared/widgets/gradient_button.dart';
import '../../shared/widgets/smart_image.dart';

class AdminManagePhotosScreen extends ConsumerStatefulWidget {
  const AdminManagePhotosScreen({super.key});

  @override
  ConsumerState<AdminManagePhotosScreen> createState() =>
      _AdminManagePhotosScreenState();
}

class _AdminManagePhotosScreenState
    extends ConsumerState<AdminManagePhotosScreen> {
  final ImagePicker _imagePicker = ImagePicker();
  bool _isUploading = false;

  Future<void> _pickAndPreviewUpload() async {
    List<String> paths = [];
    try {
      // Prefer Android native Photo Picker (`ImagePicker.pickMultiImage`) for reliable
      // scoped storage access across Android 11-16, with FilePicker fallback if empty.
      final picked = await _imagePicker.pickMultiImage(
        requestFullMetadata: false,
      );
      paths = picked.map((x) => x.path).where((p) => p.isNotEmpty).toList();
    } catch (e) {
      try {
        final res = await FilePicker.platform.pickFiles(
          type: FileType.image,
          allowMultiple: true,
        );
        paths = res?.paths.whereType<String>().toList() ?? [];
      } catch (fallbackErr) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Could not open photo picker: $fallbackErr')),
          );
        }
        return;
      }
    }

    if (paths.isEmpty || !mounted) return;

    final cats = await ref.read(localDbServiceProvider).getCategories();
    if (!mounted) return;

    final titleCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    String selectedCategory = ''; // Empty = AI auto-detect

    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              18,
              18,
              18,
              MediaQuery.of(ctx).viewInsets.bottom + 18,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Preview & Save (${paths.length} Photo${paths.length == 1 ? '' : 's'})',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    height: 92,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: paths.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 8),
                      itemBuilder: (_, idx) => ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Image.file(
                          File(paths[idx]),
                          width: 92,
                          height: 92,
                          fit: BoxFit.cover,
                          cacheWidth: 220,
                          errorBuilder: (_, _, _) => Container(
                            width: 92,
                            height: 92,
                            color: Colors.black12,
                            child: const Icon(Icons.image_outlined),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: selectedCategory,
                          decoration: const InputDecoration(
                            labelText: 'Select Album / Category',
                          ),
                          items: [
                            const DropdownMenuItem(
                              value: '',
                              child: Text('Auto-Detect via On-Device AI'),
                            ),
                            ...cats.map(
                              (c) => DropdownMenuItem(
                                value: c.name,
                                child: Text(c.name),
                              ),
                            ),
                          ],
                          onChanged: (v) =>
                              setModalState(() => selectedCategory = v ?? ''),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton.filledTonal(
                        tooltip: 'Create New Album',
                        icon: const Icon(Icons.create_new_folder_outlined),
                        onPressed: () async {
                          final albumCtrl = TextEditingController();
                          final ok = await showDialog<bool>(
                            context: ctx,
                            builder: (dCtx) => AlertDialog(
                              title: const Text('New Album'),
                              content: TextField(
                                controller: albumCtrl,
                                textCapitalization: TextCapitalization.words,
                                decoration: const InputDecoration(
                                  labelText: 'Album Name',
                                  hintText: 'e.g. Goa Trip 2026',
                                ),
                              ),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.pop(dCtx, false),
                                  child: const Text('Cancel'),
                                ),
                                FilledButton(
                                  onPressed: () {
                                    if (albumCtrl.text.trim().isEmpty) return;
                                    Navigator.pop(dCtx, true);
                                  },
                                  child: const Text('Create'),
                                ),
                              ],
                            ),
                          );
                          if (ok == true && albumCtrl.text.trim().isNotEmpty) {
                            final newCat = AdminCategoryModel(
                              id: 'cat_${DateTime.now().millisecondsSinceEpoch}',
                              name: albumCtrl.text.trim(),
                              description: 'Admin photo album',
                              isDefault: false,
                              createdAt: DateTime.now(),
                            );
                            await ref
                                .read(localDbServiceProvider)
                                .saveCategory(newCat);
                            setModalState(() {
                              if (!cats.any((c) => c.name == newCat.name)) {
                                cats.add(newCat);
                              }
                              selectedCategory = newCat.name;
                            });
                          }
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: titleCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Title / Event Name (optional)',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: descCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Description / Notes (optional)',
                    ),
                  ),
                  const SizedBox(height: 16),
                  GradientButton(
                    label: 'Save Locally & Index Faces',
                    icon: Icons.cloud_done_outlined,
                    onPressed: () => Navigator.pop(ctx, true),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    if (confirmed != true || !mounted) return;
    setState(() => _isUploading = true);
    try {
      final result = await ref
          .read(adminPhotoManagerServiceProvider)
          .uploadPhotos(
            sourcePaths: paths,
            categoryName: selectedCategory,
            titlePrefix: titleCtrl.text,
            description: descCtrl.text,
          );
      invalidateAllPhotoAndAdminProviders(ref);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Uploaded: ${result.uploaded} • Faces indexed: ${result.facesIndexed} • Skipped: ${result.duplicatesSkipped}',
            ),
            duration: const Duration(seconds: 4),
          ),
        );
        if (result.firstError != null && result.failed > 0) {
          await showDialog<void>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('Some Photos Failed to Process'),
              content: Text(result.firstError!),
              actions: [
                FilledButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('OK'),
                ),
              ],
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Upload error: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isUploading = false);
    }
  }

  Future<void> _pickAndUploadVideos() async {
    List<String> paths = [];
    try {
      final res = await FilePicker.platform.pickFiles(
        type: FileType.video,
        allowMultiple: true,
      );
      paths = res?.paths.whereType<String>().toList() ?? [];
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open video picker: $e')),
        );
      }
      return;
    }

    if (paths.isEmpty || !mounted) return;
    final cats = await ref.read(localDbServiceProvider).getCategories();
    if (!mounted) return;

    final titleCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    String selectedCategory = '';

    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              18,
              18,
              18,
              MediaQuery.of(ctx).viewInsets.bottom + 18,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Upload ${paths.length} Video${paths.length == 1 ? '' : 's'} & Index Faces',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'AI will sample frames from each video using Buffalo_SC to recognize faces inside the video.',
                    style: TextStyle(fontSize: 12.5),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: selectedCategory,
                    decoration: const InputDecoration(
                      labelText: 'Select Album / Category',
                    ),
                    items: [
                      const DropdownMenuItem(
                        value: '',
                        child: Text('Auto-Detect via On-Device AI'),
                      ),
                      ...cats.map(
                        (c) => DropdownMenuItem(
                          value: c.name,
                          child: Text(c.name),
                        ),
                      ),
                    ],
                    onChanged: (v) =>
                        setModalState(() => selectedCategory = v ?? ''),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: titleCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Video Title / Event Name (optional)',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: descCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Description / Notes (optional)',
                    ),
                  ),
                  const SizedBox(height: 16),
                  GradientButton(
                    label: 'Upload Videos & Index Faces',
                    icon: Icons.video_call_rounded,
                    onPressed: () => Navigator.pop(ctx, true),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    if (confirmed != true || !mounted) return;
    setState(() => _isUploading = true);
    try {
      final result = await ref
          .read(adminPhotoManagerServiceProvider)
          .uploadVideos(
            sourcePaths: paths,
            categoryName: selectedCategory,
            titlePrefix: titleCtrl.text,
            description: descCtrl.text,
          );
      invalidateAllPhotoAndAdminProviders(ref);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Videos uploaded: ${result.uploaded} • Faces indexed: ${result.facesIndexed} • Skipped: ${result.duplicatesSkipped}',
            ),
            duration: const Duration(seconds: 4),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Video upload error: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isUploading = false);
    }
  }

  Future<void> _editPhotoDialog(ManagedPhotoModel photo) async {
    final cats = await ref.read(localDbServiceProvider).getCategories();
    if (!mounted) return;
    final titleCtrl = TextEditingController(text: photo.title);
    final descCtrl = TextEditingController(text: photo.description);
    var cat = photo.categoryName;

    final save = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('Edit Photo Details'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: titleCtrl,
                  decoration: const InputDecoration(labelText: 'Title'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: descCtrl,
                  decoration: const InputDecoration(labelText: 'Description'),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue:
                      cats.any((c) => c.name == cat) ? cat : cats.first.name,
                  decoration: const InputDecoration(labelText: 'Category'),
                  items: cats
                      .map(
                        (c) => DropdownMenuItem(
                          value: c.name,
                          child: Text(c.name),
                        ),
                      )
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setDlg(() => cat = v);
                  },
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
      ),
    );

    if (save != true || !mounted) return;
    await ref.read(localDbServiceProvider).updateManagedPhoto(
          photo.copyWith(
            title: titleCtrl.text.trim().isEmpty ? photo.title : titleCtrl.text.trim(),
            description: descCtrl.text.trim(),
            categoryName: cat,
          ),
        );
    invalidateAllPhotoAndAdminProviders(ref);
  }

  Future<void> _deletePhoto(ManagedPhotoModel photo) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Managed Photo?'),
        content: Text(
          'Remove "${photo.title}" from the local Admin collection and face search index?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(localDbServiceProvider).deleteManagedPhoto(photo.id);
    invalidateAllPhotoAndAdminProviders(ref);
  }

  @override
  Widget build(BuildContext context) {
    final photosAsync = ref.watch(adminManagedPhotosProvider);
    final catsAsync = ref.watch(adminCategoriesProvider);
    final selectedCat = ref.watch(adminCategoryFilterProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Manage Event Photos & Videos'),
        actions: [
          IconButton(
            tooltip: 'Re-Index All Faces (Buffalo_SC)',
            icon: const Icon(Icons.face_retouching_natural_rounded),
            onPressed: _isUploading
                ? null
                : () async {
                    setState(() => _isUploading = true);
                    try {
                      final res = await ref
                          .read(adminPhotoManagerServiceProvider)
                          .reindexAllManagedMedia();
                      invalidateAllPhotoAndAdminProviders(ref);
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              'Re-indexed ${res.processed} item(s) • ${res.facesIndexed} Buffalo_SC faces ready',
                            ),
                          ),
                        );
                      }
                    } finally {
                      if (mounted) setState(() => _isUploading = false);
                    }
                  },
          ),
          IconButton(
            tooltip: 'Upload Videos',
            icon: const Icon(Icons.video_call_rounded),
            onPressed: _isUploading ? null : _pickAndUploadVideos,
          ),
          IconButton(
            tooltip: 'Upload Photos',
            icon: const Icon(Icons.add_photo_alternate_rounded),
            onPressed: _isUploading ? null : _pickAndPreviewUpload,
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: TextField(
              decoration: const InputDecoration(
                hintText: 'Search by title, description or category...',
                prefixIcon: Icon(Icons.search_rounded),
              ),
              onChanged: (v) =>
                  ref.read(adminSearchQueryProvider.notifier).state = v,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _isUploading ? null : _pickAndPreviewUpload,
                    icon: const Icon(Icons.add_photo_alternate_rounded, size: 18),
                    label: const Text('Upload Photos'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: _isUploading ? null : _pickAndUploadVideos,
                    icon: const Icon(Icons.video_call_rounded, size: 20),
                    label: const Text('Upload Videos'),
                  ),
                ),
              ],
            ),
          ),
          if (_isUploading) const LinearProgressIndicator(minHeight: 3),
          SizedBox(
            height: 44,
            child: catsAsync.when(
              loading: () => const SizedBox.shrink(),
              error: (_, _) => const SizedBox.shrink(),
              data: (cats) {
                final labels = ['All', ...cats.map((e) => e.name)];
                return ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  scrollDirection: Axis.horizontal,
                  itemCount: labels.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (_, idx) {
                    final name = labels[idx];
                    return ChoiceChip(
                      label: Text(name),
                      selected: selectedCat == name,
                      onSelected: (_) => ref
                          .read(adminCategoryFilterProvider.notifier)
                          .state = name,
                    );
                  },
                );
              },
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: photosAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => ErrorRetryWidget(
                message: e.toString(),
                onRetry: () => ref.invalidate(adminManagedPhotosProvider),
              ),
              data: (photos) {
                if (photos.isEmpty) {
                  return EmptyStateWidget(
                    icon: Icons.collections_outlined,
                    title: 'No Managed Photos or Videos Yet',
                    subtitle:
                        'Use Upload Photos or Upload Videos above to organize albums and index faces locally.',
                    actionLabel: 'Upload Photos',
                    onAction: _pickAndPreviewUpload,
                  );
                }
                return ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 110),
                  itemCount: photos.length,
                  itemBuilder: (context, idx) {
                    final item = photos[idx];
                    return Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      child: ListTile(
                        leading: ClipRRect(
                          borderRadius:
                              BorderRadius.circular(AppSpacing.radiusSm),
                          child: SizedBox(
                            width: 58,
                            height: 58,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                SmartImage(
                                  source: item.displayPath,
                                  cacheWidth: 160,
                                ),
                                if (item.isVideo)
                                  Container(
                                    color: Colors.black.withValues(alpha: 0.35),
                                    child: const Icon(
                                      Icons.play_circle_fill_rounded,
                                      color: Colors.white,
                                      size: 26,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        title: Text(
                          item.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text(
                          '${item.isVideo ? 'Video • ' : ''}${item.categoryName} • ${item.faceCount} face(s)${item.description.isNotEmpty ? '\n${item.description}' : ''}',
                        ),
                        isThreeLine: item.description.isNotEmpty,
                        trailing: PopupMenuButton<String>(
                          onSelected: (act) {
                            if (act == 'edit') _editPhotoDialog(item);
                            if (act == 'delete') _deletePhoto(item);
                          },
                          itemBuilder: (_) => const [
                            PopupMenuItem(value: 'edit', child: Text('Edit')),
                            PopupMenuItem(
                              value: 'delete',
                              child: Text('Delete'),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
