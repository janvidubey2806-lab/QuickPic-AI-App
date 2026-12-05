import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_spacing.dart';
import '../../models/user_profile_model.dart';
import '../../providers/app_state_provider.dart';
import '../../providers/core_providers.dart';

final facialRecognitionEnabledProvider = FutureProvider<bool>((ref) {
  return ref.read(storageServiceProvider).isFacialRecognitionEnabled();
});

class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  Future<void> _editNameDialog(
    BuildContext context,
    WidgetRef ref,
    String currentName,
  ) async {
    final ctrl = TextEditingController(text: currentName);
    final saved = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Update Name'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Your Name'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (saved != null && saved.trim().isNotEmpty) {
      await ref.read(userSessionProvider.notifier).saveDisplayName(saved);
    }
  }

  Future<void> _confirmDeleteFaceProfile(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Facial Profile?'),
        content: const Text(
          'This permanently removes your encrypted face template and selfie from local storage and clears face-match flags. Your original device photos remain untouched.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete Face Profile'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    await ref.read(userSessionProvider.notifier).deleteFacialProfile();
    ref.invalidate(myPhotosProvider);
    ref.invalidate(occasionSummariesProvider);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Facial profile deleted cleanly.')),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(userSessionProvider);
    final themeMode = ref.watch(themeModeProvider);
    final profile = session.profile;

    return Scaffold(
      appBar: AppBar(title: const Text('Profile & Privacy')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 110),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 34,
                    backgroundColor:
                        AppColors.electricBlue.withValues(alpha: 0.14),
                    backgroundImage: profile?.selfiePath != null &&
                            File(profile!.selfiePath!).existsSync()
                        ? FileImage(File(profile.selfiePath!))
                        : null,
                    child: profile?.selfiePath == null
                        ? const Icon(
                            Icons.person_rounded,
                            size: 34,
                            color: AppColors.electricBlue,
                          )
                        : null,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          profile?.displayName ?? 'User',
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Icon(
                              session.hasFaceProfile
                                  ? Icons.verified_user_rounded
                                  : Icons.warning_amber_rounded,
                              size: 15,
                              color: session.hasFaceProfile
                                  ? AppColors.success
                                  : AppColors.warning,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              session.hasFaceProfile
                                  ? 'AES-256-GCM Face Profile Active'
                                  : 'No Face Profile Stored',
                              style: const TextStyle(fontSize: 12.5),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Edit Name',
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: () => _editNameDialog(
                      context,
                      ref,
                      profile?.displayName ?? '',
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.camera_front_rounded),
                  title: Text(
                    session.hasFaceProfile
                        ? 'Retake Face Selfie'
                        : 'Register Face Selfie',
                  ),
                  subtitle: const Text(
                    'Updates your encrypted template and re-scores scanned photos offline',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.push('/selfie?retake=true'),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.document_scanner_outlined),
                  title: const Text('Scan Device Gallery'),
                  subtitle: Text(
                    '${session.scannedCount} indexed • ${session.matchedCount} matched',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.push('/scan?fromApp=true'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          Text(
            'Face Match Sensitivity',
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          Card(
            child: RadioGroup<MatchThresholdMode>(
              groupValue: profile?.thresholdMode ?? MatchThresholdMode.balanced,
              onChanged: (v) async {
                if (session.isBusy || v == null) return;
                await ref
                    .read(userSessionProvider.notifier)
                    .updateThresholdMode(v);
                ref.invalidate(myPhotosProvider);
                ref.invalidate(occasionSummariesProvider);
              },
              child: Column(
                children: MatchThresholdMode.values.map((mode) {
                  return RadioListTile<MatchThresholdMode>(
                    title: Text(
                      '${mode.label} (${(mode.threshold * 100).round()}%)',
                    ),
                    subtitle: Text(mode.description),
                    value: mode,
                  );
                }).toList(),
              ),
            ),
          ),
          const SizedBox(height: 18),
          Text(
            'Appearance',
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: SegmentedButton<ThemeMode>(
                segments: const [
                  ButtonSegment(
                    value: ThemeMode.system,
                    label: Text('System'),
                    icon: Icon(Icons.brightness_auto_rounded),
                  ),
                  ButtonSegment(
                    value: ThemeMode.light,
                    label: Text('Light'),
                    icon: Icon(Icons.light_mode_rounded),
                  ),
                  ButtonSegment(
                    value: ThemeMode.dark,
                    label: Text('Dark'),
                    icon: Icon(Icons.dark_mode_rounded),
                  ),
                ],
                selected: {themeMode},
                onSelectionChanged: (set) {
                  if (set.isNotEmpty) {
                    ref.read(themeModeProvider.notifier).setMode(set.first);
                  }
                },
              ),
            ),
          ),
          const SizedBox(height: 18),
          Text(
            'Offline Biometric Privacy',
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.success.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
              border: Border.all(
                color: AppColors.success.withValues(alpha: 0.28),
              ),
            ),
            child: const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.lock_rounded, color: AppColors.success),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'All AI face embeddings and scene labels run locally on your Android CPU/GPU. Facial vectors are encrypted using AES-256-GCM with keys stored inside Android Keystore. Internet permission is disabled.',
                    style: TextStyle(fontSize: 12.5, height: 1.45),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Card(
            child: Column(
              children: [
                SwitchListTile(
                  secondary: const Icon(Icons.face_retouching_natural_rounded),
                  title: const Text('Enable Facial Recognition'),
                  subtitle: const Text(
                    'Turn off anytime to pause automatic face matching',
                  ),
                  value: ref.watch(facialRecognitionEnabledProvider).valueOrNull ??
                      true,
                  onChanged: (enabled) async {
                    await ref
                        .read(storageServiceProvider)
                        .setFacialRecognitionEnabled(enabled);
                    ref.invalidate(facialRecognitionEnabledProvider);
                  },
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.privacy_tip_outlined),
                  title: const Text('Privacy Policy & Face Data Usage'),
                  subtitle: const Text(
                    'How your on-device biometric template is protected',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => showDialog<void>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      title: const Text('Privacy & Biometric Policy'),
                      content: const SingleChildScrollView(
                        child: Text(
                          '1. Local-Only Processing: All face detection and Buffalo_SC 512-D embeddings run 100% offline on your device.\n\n'
                          '2. AES-256-GCM Encryption: Your facial vector is encrypted with a hardware-backed key in Android Keystore.\n\n'
                          '3. Zero Cloud Upload: Neither your selfie, gallery photos, videos, nor face embeddings ever leave your phone.\n\n'
                          '4. Full Control: You can disable facial recognition or permanently delete your facial profile anytime from this screen.',
                          style: TextStyle(fontSize: 13, height: 1.45),
                        ),
                      ),
                      actions: [
                        FilledButton(
                          onPressed: () => Navigator.pop(ctx),
                          child: const Text('Understood'),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.warning,
              side: const BorderSide(color: AppColors.warning),
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            onPressed: session.hasFaceProfile
                ? () => _confirmDeleteFaceProfile(context, ref)
                : null,
            icon: const Icon(Icons.face_retouching_off_outlined),
            label: const Text('Delete Facial Profile'),
          ),
          const SizedBox(height: 10),
          TextButton.icon(
            onPressed: () => context.go('/welcome'),
            icon: const Icon(Icons.swap_horiz_rounded),
            label: const Text('Return to Start Screen'),
          ),
        ],
      ),
    );
  }
}
