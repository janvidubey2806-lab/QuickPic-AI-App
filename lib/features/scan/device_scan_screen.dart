import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_spacing.dart';
import '../../models/scan_progress_model.dart';
import '../../providers/app_state_provider.dart';
import '../../providers/core_providers.dart';
import '../../shared/widgets/gradient_button.dart';

class DeviceScanScreen extends ConsumerWidget {
  final bool fromInsideApp;

  const DeviceScanScreen({super.key, this.fromInsideApp = false});

  Future<void> _pickManualFiles(WidgetRef ref) async {
    final res = await FilePicker.platform.pickFiles(
      type: FileType.image,
      allowMultiple: true,
    );
    if (res == null) return;
    final paths = res.paths.whereType<String>().toList();
    if (paths.isEmpty) return;
    await ref.read(scanControllerProvider.notifier).scanManualFiles(paths);
  }

  Future<void> _finishToGallery(BuildContext context, WidgetRef ref) async {
    await ref.read(userSessionProvider.notifier).completeOnboarding();
    if (!context.mounted) return;
    if (fromInsideApp) {
      context.pop();
    } else {
      context.go('/my-photos');
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scan = ref.watch(scanControllerProvider);
    final controller = ref.read(scanControllerProvider.notifier);

    return Scaffold(
      appBar: AppBar(
        leading: fromInsideApp
            ? IconButton(
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: () => context.pop(),
              )
            : null,
        title: Text(fromInsideApp ? 'Scan Device Photos' : 'Step 3 of 3'),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  gradient: AppColors.heroCardGradient,
                  borderRadius: BorderRadius.circular(AppSpacing.radiusLg),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      Icons.photo_library_rounded,
                      color: Colors.white,
                      size: 36,
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'On-Device Gallery Scanner',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Scans photos directly from Android scoped storage in safe batches. Already scanned files are skipped automatically so you can pause or resume anytime.',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.85),
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 22),
              if (scan.status == ScanStatus.scanning ||
                  scan.status == ScanStatus.paused ||
                  scan.status == ScanStatus.completed ||
                  scan.status == ScanStatus.cancelled) ...[
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              switch (scan.status) {
                                ScanStatus.scanning => 'Scanning on-device...',
                                ScanStatus.paused => 'Scan Paused',
                                ScanStatus.completed => 'Scan Complete',
                                ScanStatus.cancelled => 'Scan Stopped',
                                _ => 'Preparing...',
                              },
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 15,
                              ),
                            ),
                            Text(
                              '${scan.processedCount} / ${scan.totalDiscovered}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                color: AppColors.electricBlue,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        LinearProgressIndicator(
                          value: scan.totalDiscovered > 0 ? scan.progress : null,
                          minHeight: 8,
                          borderRadius: BorderRadius.circular(99),
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 14,
                          runSpacing: 8,
                          children: [
                            _StatChip(
                              label: 'Your Matches',
                              value: '${scan.matchedCount}',
                              color: AppColors.success,
                            ),
                            _StatChip(
                              label: 'Already Indexed',
                              value: '${scan.skippedAlreadyScanned}',
                              color: AppColors.info,
                            ),
                            if (scan.failedCount > 0)
                              _StatChip(
                                label: 'Skipped/Corrupt',
                                value: '${scan.failedCount}',
                                color: AppColors.warning,
                              ),
                          ],
                        ),
                        if (scan.currentFileName != null) ...[
                          const SizedBox(height: 10),
                          Text(
                            'File: ${scan.currentFileName}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
              ],
              if (scan.status == ScanStatus.permissionDenied ||
                  scan.status == ScanStatus.error) ...[
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.warning.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        scan.errorMessage ??
                            'Storage permission is needed to scan gallery albums automatically.',
                        style: const TextStyle(fontSize: 13),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          TextButton.icon(
                            onPressed: () => ref
                                .read(photoScannerServiceProvider)
                                .openAppSettings(),
                            icon: const Icon(Icons.settings_outlined),
                            label: const Text('Open App Settings'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
              ],
              if (scan.status == ScanStatus.scanning) ...[
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: controller.pause,
                        icon: const Icon(Icons.pause_rounded),
                        label: const Text('Pause'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: controller.cancel,
                        icon: const Icon(Icons.stop_rounded),
                        label: const Text('Cancel'),
                      ),
                    ),
                  ],
                ),
              ] else if (scan.status == ScanStatus.paused) ...[
                Row(
                  children: [
                    Expanded(
                      child: GradientButton(
                        label: 'Resume Scan',
                        icon: Icons.play_arrow_rounded,
                        onPressed: controller.resume,
                      ),
                    ),
                    const SizedBox(width: 12),
                    OutlinedButton.icon(
                      onPressed: controller.cancel,
                      icon: const Icon(Icons.stop_rounded),
                      label: const Text('Stop'),
                    ),
                  ],
                ),
              ] else if (scan.status == ScanStatus.completed) ...[
                GradientButton(
                  label: fromInsideApp ? 'Done' : 'Explore My Photos',
                  icon: Icons.photo_library_rounded,
                  onPressed: () => _finishToGallery(context, ref),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: controller.startGalleryScan,
                  icon: const Icon(Icons.sync_rounded),
                  label: const Text('Scan New Photos Again'),
                ),
              ] else ...[
                GradientButton(
                  label: 'Scan Device Photos',
                  icon: Icons.document_scanner_rounded,
                  isLoading: scan.status == ScanStatus.requestingPermission,
                  onPressed: controller.startGalleryScan,
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: () => _pickManualFiles(ref),
                  icon: const Icon(Icons.add_photo_alternate_outlined),
                  label: const Text('Pick Specific Photos Manually'),
                ),
                if (!fromInsideApp) ...[
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: () => _finishToGallery(context, ref),
                    child: const Text('Skip Scan & Open App'),
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _StatChip extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _StatChip({
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppSpacing.radiusFull),
      ),
      child: Text(
        '$label: $value',
        style: TextStyle(
          color: color,
          fontWeight: FontWeight.w700,
          fontSize: 12,
        ),
      ),
    );
  }
}
