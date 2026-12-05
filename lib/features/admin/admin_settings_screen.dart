import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_spacing.dart';
import '../../providers/admin_provider.dart';
import '../../providers/core_providers.dart';
import '../../services/backup_service.dart';
import '../../services/local_db_service.dart';

class AdminSettingsScreen extends ConsumerWidget {
  const AdminSettingsScreen({super.key});

  Future<void> _changePasswordDialog(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final currCtrl = TextEditingController();
    final newCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();
    final formKey = GlobalKey<FormState>();

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Change Admin Password'),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: currCtrl,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'Current Password'),
                validator: (v) =>
                    (v == null || v.isEmpty) ? 'Required' : null,
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: newCtrl,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'New Password (min 6 chars)',
                ),
                validator: (v) => (v == null || v.length < 6)
                    ? 'At least 6 characters'
                    : null,
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: confirmCtrl,
                obscureText: true,
                decoration:
                    const InputDecoration(labelText: 'Confirm New Password'),
                validator: (v) =>
                    (v != newCtrl.text) ? 'Passwords do not match' : null,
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
            onPressed: () {
              if (formKey.currentState!.validate()) {
                Navigator.pop(ctx, true);
              }
            },
            child: const Text('Update'),
          ),
        ],
      ),
    );

    if (saved != true || !context.mounted) return;
    try {
      await ref.read(adminAuthProvider.notifier).changePassword(
            currentPassword: currCtrl.text,
            newPassword: newCtrl.text,
          );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Admin password updated cleanly.')),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString())),
        );
      }
    }
  }

  Future<void> _exportBackup(BuildContext context, WidgetRef ref) async {
    final db = ref.read(localDbServiceProvider);
    if (db is! LocalDbService) return;
    final passCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Export Encrypted Backup'),
        content: TextField(
          controller: passCtrl,
          obscureText: true,
          decoration: const InputDecoration(
            labelText: 'Backup Passphrase (min 4 chars)',
            hintText: 'Used to encrypt & restore your backup',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (passCtrl.text.trim().length < 4) return;
              Navigator.pop(ctx, true);
            },
            child: const Text('Export'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    try {
      final file = await BackupService(db).exportEncryptedBackup(passCtrl.text);
      if (!context.mounted) return;
      await Share.shareXFiles(
        [XFile(file.path)],
        subject: 'QuickPic AI Encrypted Backup',
      );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Encrypted backup saved: ${file.path}')),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Backup failed: $e')),
        );
      }
    }
  }

  Future<void> _restoreBackup(BuildContext context, WidgetRef ref) async {
    final db = ref.read(localDbServiceProvider);
    if (db is! LocalDbService) return;
    final picked = await FilePicker.platform.pickFiles(type: FileType.any);
    final path = picked?.files.single.path;
    if (path == null || path.isEmpty || !context.mounted) return;

    final passCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Restore Encrypted Backup'),
        content: TextField(
          controller: passCtrl,
          obscureText: true,
          decoration: const InputDecoration(
            labelText: 'Enter Backup Passphrase',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Validate & Restore'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    try {
      final res = await BackupService(db).restoreEncryptedBackup(
        path,
        passCtrl.text,
      );
      invalidateAllPhotoAndAdminProviders(ref);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Restored ${res.categories} album(s) & ${res.mediaItems} media item(s)!',
            ),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Restore failed: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final adminAuth = ref.watch(adminAuthProvider);
    final statsAsync = ref.watch(adminStatsProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Admin Settings')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 110),
        children: [
          Card(
            child: ListTile(
              leading: CircleAvatar(
                backgroundColor:
                    AppColors.electricBlue.withValues(alpha: 0.14),
                child: const Icon(
                  Icons.admin_panel_settings_rounded,
                  color: AppColors.electricBlue,
                ),
              ),
              title: Text(
                adminAuth.account?.username ?? 'admin',
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
              subtitle: const Text(
                'Salted PBKDF2-HMAC-SHA256 Protected Account',
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.lock_reset_rounded),
                  title: const Text('Change Administrator Password'),
                  subtitle: const Text('Replaces stored salted hash in SQLite'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _changePasswordDialog(context, ref),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.memory_rounded),
                  title: const Text('On-Device AI Models'),
                  subtitle: const Text(
                    'InsightFace Buffalo_SC (det_500m + w600k_mbf 512-D) + Google ML Kit Image Labeling (Offline)',
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.backup_rounded),
                  title: const Text('Export Encrypted Local Backup'),
                  subtitle: const Text(
                    'Save AES-256-GCM encrypted albums & index (.qpbackup)',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _exportBackup(context, ref),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.restore_rounded),
                  title: const Text('Restore & Validate Backup'),
                  subtitle: const Text(
                    'Import & verify SHA-256 checksum from a .qpbackup file',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _restoreBackup(context, ref),
                ),
                const Divider(height: 1),
                statsAsync.when(
                  loading: () => const ListTile(title: Text('Loading stats...')),
                  error: (_, _) => const SizedBox.shrink(),
                  data: (stats) => ListTile(
                    leading: const Icon(Icons.sd_storage_outlined),
                    title: const Text('Local Storage Summary'),
                    subtitle: Text(
                      '${stats['managedPhotos'] ?? 0} managed photos • ${stats['indexedFaces'] ?? 0} encrypted face vectors',
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.info.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
            ),
            child: const Text(
              AppStrings.localAdminNotice,
              style: TextStyle(fontSize: 12.5, height: 1.45),
            ),
          ),
          const SizedBox(height: 18),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.error,
              side: const BorderSide(color: AppColors.error),
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            onPressed: () async {
              await ref.read(adminAuthProvider.notifier).logout();
              if (context.mounted) context.go('/welcome');
            },
            icon: const Icon(Icons.logout_rounded),
            label: const Text('Log Out of Admin Panel'),
          ),
        ],
      ),
    );
  }
}
