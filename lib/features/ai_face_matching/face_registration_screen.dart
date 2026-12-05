import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_spacing.dart';
import '../../providers/admin_provider.dart';
import '../../providers/app_state_provider.dart';
import '../../providers/core_providers.dart';
import '../../services/on_device_ai_service.dart';
import '../../shared/widgets/gradient_button.dart';

/// Step 2 of onboarding – Photo Recognition.
/// User picks ANY photo (selfie, group shot, scenery, etc.).
/// On-device AI recognizes faces + occasion/scene → saves profile →
/// shows rich AI results dialog → navigates to scan or home.
class SelfieRegistrationScreen extends ConsumerStatefulWidget {
  final bool isRetake;

  const SelfieRegistrationScreen({super.key, this.isRetake = false});

  @override
  ConsumerState<SelfieRegistrationScreen> createState() =>
      _SelfieRegistrationScreenState();
}

class _SelfieRegistrationScreenState
    extends ConsumerState<SelfieRegistrationScreen> {
  final ImagePicker _picker = ImagePicker();
  bool _consentAccepted = false;
  String? _capturedPath;
  bool _isProcessing = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _recoverLostCameraSelfie();
  }

  Future<void> _recoverLostCameraSelfie() async {
    try {
      final response = await _picker.retrieveLostData();
      if (response.isEmpty) return;
      final file = response.file;
      if (file != null && mounted) {
        setState(() {
          _capturedPath = file.path;
          _consentAccepted = true;
        });
      }
    } catch (_) {}
  }

  // ------------------------------------------------------------------ pick photo
  Future<void> _pickPhoto({ImageSource source = ImageSource.camera}) async {
    setState(() => _error = null);
    try {
      final XFile? picked = await _picker.pickImage(
        source: source,
        preferredCameraDevice: CameraDevice.front,
        imageQuality: 92,
      );
      if (picked == null) return;
      setState(() {
        _capturedPath = picked.path;
        // auto-accept consent when user picks a photo
        _consentAccepted = true;
      });
    } catch (e) {
      setState(() {
        _error =
            'Could not access ${source == ImageSource.camera ? 'camera' : 'gallery'}. '
            'Please allow permission in Android Settings.';
      });
    }
  }

  // ------------------------------------------------- recognize & continue
  Future<void> _recognizeAndContinue() async {
    final path = _capturedPath;
    if (path == null) {
      await _pickPhoto(source: ImageSource.camera);
      return;
    }

    setState(() {
      _isProcessing = true;
      _error = null;
    });

    try {
      // Run full on-device AI recognition
      final SelfieExtractionResult result = await ref
          .read(userSessionProvider.notifier)
          .registerSelfieWithConsent(path);

      if (!mounted) return;

      // Invalidate cached photo lists so new matches show immediately
      ref.invalidate(myPhotosProvider);
      ref.invalidate(occasionSummariesProvider);
      final matchedCount = ref.read(userSessionProvider).matchedCount;

      // Build song suggestion
      final customCatalog = ref.read(adminMusicMetadataProvider).valueOrNull;
      final songs = ref.read(musicCatalogServiceProvider).recommendForOccasion(
            result.detectedOccasion,
            customCatalog: customCatalog,
          );

      // Show rich AI results dialog and let user jump straight to matches or scan gallery
      final goToMatches = await _showRecognitionResultDialog(
        result,
        songs.map((s) => s.title).toList(),
        matchedCount: matchedCount,
      );

      if (!mounted) return;
      await ref.read(userSessionProvider.notifier).completeOnboarding();
      if (!mounted) return;
      if (goToMatches || !widget.isRetake) {
        context.go('/my-photos');
      } else {
        context.pop();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Recognition failed: $e\n\nTry a clearer photo with good lighting.';
      });
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  // ------------------------------------------------- rich results dialog
  Future<bool> _showRecognitionResultDialog(
    SelfieExtractionResult result,
    List<String> songTitles, {
    int matchedCount = 0,
  }) async {
    final hasFace = result.detectedFaceCount > 0;
    final tags = result.detectedLabels.isNotEmpty
        ? result.detectedLabels.take(6).join(', ')
        : 'General';
    final occasion = result.detectedOccasion;
    final topSong = songTitles.isNotEmpty ? songTitles.first : 'Celebration Mix';
    final alternateSongs =
        songTitles.length > 1 ? songTitles.skip(1).take(2).join(', ') : '';

    final choice = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ── Header ──
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: AppColors.electricBlue.withValues(alpha: 0.12),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.auto_awesome_rounded,
                      color: AppColors.electricBlue,
                      size: 26,
                    ),
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'AI Recognition Done! ✓',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
              const Divider(height: 24),

              // ── Recognition Mode ──
              _ResultRow(
                icon: hasFace ? Icons.face_retouching_natural : Icons.image_search,
                color: hasFace ? AppColors.success : AppColors.electricBlue,
                label: hasFace
                    ? 'Faces Recognized'
                    : 'Scene / Photo Recognized',
                value: hasFace
                    ? '${result.detectedFaceCount} face${result.detectedFaceCount > 1 ? 's' : ''} — Buffalo_SC AI face ID saved securely'
                    : 'Scene matching enabled (no face needed)',
              ),
              const SizedBox(height: 10),

              // ── Occasion ──
              _ResultRow(
                icon: Icons.celebration_rounded,
                color: Colors.orange,
                label: 'Occasion / Function',
                value: occasion,
              ),
              const SizedBox(height: 10),

              // ── Tags ──
              _ResultRow(
                icon: Icons.label_outline_rounded,
                color: Colors.purple,
                label: 'Recognized Tags',
                value: tags,
              ),
              const SizedBox(height: 10),

              // ── Music suggestion ──
              _ResultRow(
                icon: Icons.music_note_rounded,
                color: Colors.pink,
                label: 'Suggested Song',
                value: topSong,
              ),
              if (alternateSongs.isNotEmpty) ...[
                const SizedBox(height: 4),
                Padding(
                  padding: const EdgeInsets.only(left: 36),
                  child: Text(
                    'Also try: $alternateSongs',
                    style: const TextStyle(fontSize: 11.5, color: Colors.grey),
                  ),
                ),
              ],
              const SizedBox(height: 10),

              // ── Video suggestion ──
              _ResultRow(
                icon: Icons.movie_creation_rounded,
                color: Colors.teal,
                label: 'Video Ideas',
                value: _videoSuggestion(occasion),
              ),
              const Divider(height: 24),

              // ── Matches found in Albums & Indexed Photos ──
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: (matchedCount > 0 ? AppColors.success : AppColors.electricBlue)
                      .withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    Icon(
                      matchedCount > 0
                          ? Icons.check_circle_rounded
                          : Icons.search_rounded,
                      size: 18,
                      color: matchedCount > 0
                          ? AppColors.success
                          : AppColors.electricBlue,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        matchedCount > 0
                            ? 'Found $matchedCount matching photo(s) & video(s) in Admin Albums & Gallery!'
                            : 'Profile saved! Scan your device gallery or check Admin albums for your photos & videos.',
                        style: const TextStyle(
                            fontSize: 12.5, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () => Navigator.pop(ctx, true),
                  icon: const Icon(Icons.photo_library_rounded),
                  label: Text(
                    matchedCount > 0
                        ? 'View Photos & Videos ($matchedCount)'
                        : 'View My Photos & Videos',
                  ),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return choice ?? false;
  }

  String _videoSuggestion(String occasion) {
    switch (occasion.toLowerCase()) {
      case 'birthday':
        return 'Birthday Highlights Reel • Wishes Montage';
      case 'wedding':
        return 'Wedding Cinematic Video • Love Story Slideshow';
      case 'anniversary':
        return 'Anniversary Memories Video • Couple Journey';
      case 'travel':
        return 'Travel Vlog • Adventure Montage';
      case 'family':
        return 'Family Memories Album • Together Forever';
      case 'festival':
        return 'Festival Celebration Video • Festive Moments';
      default:
        return 'Photo Slideshow • Memories Video';
    }
  }

  // ------------------------------------------------------------------ build
  @override
  Widget build(BuildContext context) {
    final session = ref.watch(userSessionProvider);
    final name = session.profile?.displayName ?? 'there';

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.isRetake ? 'Update Recognition Photo' : 'Step 2 of 3'),
        centerTitle: true,
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ── Title ──
              Text(
                widget.isRetake
                    ? 'Hi $name, update your recognition photo'
                    : 'Hi $name, let\'s recognize your photo',
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
              ),
              const SizedBox(height: 10),
              // ── Subtitle ──
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppColors.electricBlue.withValues(alpha: 0.07),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.auto_awesome_rounded,
                            size: 18, color: AppColors.electricBlue),
                        SizedBox(width: 6),
                        Text(
                          'How Photo Recognition Works',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: AppColors.electricBlue,
                          ),
                        ),
                      ],
                    ),
                    SizedBox(height: 8),
                    Text(
                      '📸  Pick ANY photo — selfie, group photo, or scenery\n'
                      '🧠  AI recognizes faces + occasion/scene on-device\n'
                      '🔍  App finds ALL matching photos in your gallery\n'
                      '🎵  Get song & video suggestions based on the occasion\n'
                      '🔒  Everything stays on your phone — 100% private',
                      style: TextStyle(fontSize: 13, height: 1.7),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 22),

              // ── Photo preview ──
              Center(
                child: GestureDetector(
                  onTap: _isProcessing
                      ? null
                      : () => _pickPhoto(source: ImageSource.camera),
                  child: Container(
                    width: 220,
                    height: 250,
                    decoration: BoxDecoration(
                      color: AppColors.electricBlue.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(28),
                      border: Border.all(
                        color: _capturedPath != null
                            ? AppColors.success
                            : AppColors.electricBlue.withValues(alpha: 0.4),
                        width: 2.5,
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: _capturedPath != null
                        ? Stack(
                            fit: StackFit.expand,
                            children: [
                              Image.file(
                                File(_capturedPath!),
                                fit: BoxFit.cover,
                              ),
                              Positioned(
                                bottom: 10,
                                right: 10,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 5),
                                  decoration: BoxDecoration(
                                    color: AppColors.success.withValues(alpha: 0.9),
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.check_circle,
                                          color: Colors.white, size: 14),
                                      SizedBox(width: 4),
                                      Text(
                                        'Photo Selected',
                                        style: TextStyle(
                                            color: Colors.white, fontSize: 11),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          )
                        : const Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.add_photo_alternate_rounded,
                                size: 72,
                                color: AppColors.electricBlue,
                              ),
                              SizedBox(height: 14),
                              Text(
                                'Tap to Take Photo',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 15,
                                  color: AppColors.electricBlue,
                                ),
                              ),
                              SizedBox(height: 4),
                              Text(
                                'Any photo works!\nSelfie, group, or scenery',
                                textAlign: TextAlign.center,
                                style: TextStyle(fontSize: 12, height: 1.4),
                              ),
                            ],
                          ),
                  ),
                ),
              ),
              const SizedBox(height: 20),

              // ── Consent checkbox (subtle, required) ──
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
                  border: Border.all(
                    color: _consentAccepted
                        ? AppColors.success.withValues(alpha: 0.5)
                        : AppColors.lightBorder,
                  ),
                ),
                child: CheckboxListTile(
                  value: _consentAccepted,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  dense: true,
                  title: const Text(
                    'I agree to on-device recognition',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                  ),
                  subtitle: const Text(
                    'Your photo is processed locally. Nothing is uploaded. You can delete your data anytime in Profile.',
                    style: TextStyle(fontSize: 11.5),
                  ),
                  onChanged: _isProcessing
                      ? null
                      : (v) => setState(() => _consentAccepted = v ?? false),
                ),
              ),

              // ── Error message ──
              if (_error != null) ...[
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.error.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                    border: Border.all(
                        color: AppColors.error.withValues(alpha: 0.3)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.error_outline,
                          color: AppColors.error, size: 20),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _error!,
                          style: const TextStyle(
                            color: AppColors.error,
                            fontSize: 12.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 20),

              // ── Action buttons ──
              if (_capturedPath == null) ...[
                // No photo yet — show camera + gallery
                GradientButton(
                  label: 'Take Selfie / Photo',
                  icon: Icons.camera_alt_rounded,
                  isLoading: _isProcessing,
                  onPressed: () => _pickPhoto(source: ImageSource.camera),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: _isProcessing
                      ? null
                      : () => _pickPhoto(source: ImageSource.gallery),
                  icon: const Icon(Icons.photo_library_outlined),
                  label: const Text('Choose from Gallery'),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ] else ...[
                // Photo selected — show recognize button
                if (!_consentAccepted)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Text(
                      '☝️ Please accept the consent checkbox above to continue.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          color: Colors.orange.shade700, fontSize: 12.5),
                    ),
                  ),
                GradientButton(
                  label: _isProcessing
                      ? 'AI Recognizing...'
                      : '🧠  Recognize & Find My Photos',
                  icon: Icons.auto_awesome_rounded,
                  isLoading: _isProcessing,
                  onPressed: _consentAccepted ? _recognizeAndContinue : null,
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _isProcessing
                            ? null
                            : () => _pickPhoto(source: ImageSource.camera),
                        icon: const Icon(Icons.camera_alt_outlined, size: 18),
                        label: const Text('Retake'),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _isProcessing
                            ? null
                            : () => _pickPhoto(source: ImageSource.gallery),
                        icon: const Icon(Icons.photo_library_outlined, size: 18),
                        label: const Text('Gallery'),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 30),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Small helper widget for result rows in dialog ──
class _ResultRow extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String label;
  final String value;

  const _ResultRow({
    required this.icon,
    required this.color,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: color, size: 20),
        const SizedBox(width: 10),
        Expanded(
          child: RichText(
            text: TextSpan(
              style: DefaultTextStyle.of(context).style,
              children: [
                TextSpan(
                  text: '$label: ',
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
                TextSpan(
                  text: value,
                  style: const TextStyle(fontSize: 13),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
