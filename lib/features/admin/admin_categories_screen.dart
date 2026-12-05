import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import '../../core/constants/app_colors.dart';
import '../../models/admin_models.dart';
import '../../providers/admin_provider.dart';
import '../../providers/core_providers.dart';

class AdminCategoriesScreen extends ConsumerWidget {
  const AdminCategoriesScreen({super.key});

  Future<void> _categoryDialog(
    BuildContext context,
    WidgetRef ref, {
    AdminCategoryModel? existing,
  }) async {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final descCtrl = TextEditingController(text: existing?.description ?? '');

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(existing == null ? 'New Album / Category' : 'Edit Album'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Album / Category Name',
                hintText: 'e.g. Goa Trip 2026',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: descCtrl,
              decoration: const InputDecoration(labelText: 'Description'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (nameCtrl.text.trim().isEmpty) return;
              Navigator.pop(ctx, true);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (saved != true || !context.mounted) return;
    final cleanName = nameCtrl.text.trim();
    final record = existing != null
        ? existing.copyWith(
            name: cleanName,
            description: descCtrl.text.trim(),
          )
        : AdminCategoryModel(
            id: 'cat_${DateTime.now().millisecondsSinceEpoch}',
            name: cleanName,
            description: descCtrl.text.trim(),
            isDefault: false,
            createdAt: DateTime.now(),
          );
    await ref.read(localDbServiceProvider).saveCategory(record);
    invalidateAllPhotoAndAdminProviders(ref);
  }

  Future<void> _deleteCategory(
    BuildContext context,
    WidgetRef ref,
    AdminCategoryModel cat,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete "${cat.name}"?'),
        content: const Text(
          'Any managed photos in this category will be reassigned to "Other Celebrations".',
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
    await ref.read(localDbServiceProvider).deleteCategory(cat.id);
    invalidateAllPhotoAndAdminProviders(ref);
  }

  Future<void> _uploadToAlbum(
    BuildContext context,
    WidgetRef ref,
    AdminCategoryModel cat,
  ) async {
    List<String> paths = [];
    try {
      final picked = await ImagePicker().pickMultiImage(
        requestFullMetadata: false,
      );
      paths = picked.map((x) => x.path).where((p) => p.isNotEmpty).toList();
    } catch (_) {
      try {
        final res = await FilePicker.platform.pickFiles(
          type: FileType.image,
          allowMultiple: true,
        );
        paths = res?.paths.whereType<String>().toList() ?? [];
      } catch (_) {}
    }
    if (paths.isEmpty || !context.mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Uploading ${paths.length} photo(s) to "${cat.name}" & indexing faces...'),
      ),
    );
    final result = await ref
        .read(adminPhotoManagerServiceProvider)
        .uploadPhotos(
          sourcePaths: paths,
          categoryName: cat.name,
        );
    invalidateAllPhotoAndAdminProviders(ref);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Added ${result.uploaded} photo(s) to "${cat.name}" (${result.facesIndexed} faces indexed)',
        ),
        duration: const Duration(seconds: 4),
      ),
    );
  }

  Future<void> _uploadVideosToAlbum(
    BuildContext context,
    WidgetRef ref,
    AdminCategoryModel cat,
  ) async {
    List<String> paths = [];
    try {
      final res = await FilePicker.platform.pickFiles(
        type: FileType.video,
        allowMultiple: true,
      );
      paths = res?.paths.whereType<String>().toList() ?? [];
    } catch (_) {}
    if (paths.isEmpty || !context.mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Uploading ${paths.length} video(s) to "${cat.name}" & indexing faces...'),
      ),
    );
    final result = await ref
        .read(adminPhotoManagerServiceProvider)
        .uploadVideos(
          sourcePaths: paths,
          categoryName: cat.name,
        );
    invalidateAllPhotoAndAdminProviders(ref);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Added ${result.uploaded} video(s) to "${cat.name}" (${result.facesIndexed} faces indexed)',
        ),
        duration: const Duration(seconds: 4),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final catsAsync = ref.watch(adminCategoriesProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Albums & Categories'),
        actions: [
          IconButton(
            tooltip: 'Create Album',
            icon: const Icon(Icons.add_circle_outline_rounded),
            onPressed: () => _categoryDialog(context, ref),
          ),
        ],
      ),
      body: catsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Error: $e')),
        data: (cats) => ListView.builder(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 110),
          itemCount: cats.length,
          itemBuilder: (context, idx) {
            final cat = cats[idx];
            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                leading: CircleAvatar(
                  backgroundColor:
                      AppColors.electricBlue.withValues(alpha: 0.14),
                  child: const Icon(
                    Icons.category_rounded,
                    color: AppColors.electricBlue,
                  ),
                ),
                title: Text(
                  cat.name,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: Text(
                  '${cat.description.isEmpty ? 'Custom occasion category' : cat.description}\n${cat.photoCount} photo(s)',
                ),
                isThreeLine: true,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Upload Multiple Photos to Album',
                      icon: const Icon(Icons.add_photo_alternate_outlined,
                          color: AppColors.electricBlue),
                      onPressed: () => _uploadToAlbum(context, ref, cat),
                    ),
                    IconButton(
                      tooltip: 'Upload Videos to Album',
                      icon: const Icon(Icons.video_call_outlined,
                          color: AppColors.indigoAccent),
                      onPressed: () => _uploadVideosToAlbum(context, ref, cat),
                    ),
                    IconButton(
                      tooltip: 'Edit',
                      icon: const Icon(Icons.edit_outlined),
                      onPressed: () => _categoryDialog(context, ref, existing: cat),
                    ),
                    if (!cat.isDefault)
                      IconButton(
                        tooltip: 'Delete',
                        icon: const Icon(Icons.delete_outline_rounded,
                            color: AppColors.error),
                        onPressed: () => _deleteCategory(context, ref, cat),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
