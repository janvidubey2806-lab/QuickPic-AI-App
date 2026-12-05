import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';
import '../../core/constants/app_colors.dart';
import '../../models/scanned_photo_model.dart';

class MatchedVideoPlayerDialog extends StatefulWidget {
  final ScannedPhotoModel video;

  const MatchedVideoPlayerDialog({super.key, required this.video});

  static Future<void> show(BuildContext context, ScannedPhotoModel video) {
    return showDialog<void>(
      context: context,
      barrierColor: Colors.black87,
      builder: (_) => MatchedVideoPlayerDialog(video: video),
    );
  }

  @override
  State<MatchedVideoPlayerDialog> createState() =>
      _MatchedVideoPlayerDialogState();
}

class _MatchedVideoPlayerDialogState extends State<MatchedVideoPlayerDialog> {
  static const _videoChannel =
      MethodChannel('com.quickpic.smartphoto/video_encoder');

  VideoPlayerController? _controller;
  String? _error;
  bool _saving = false;
  bool _preparingClip = false;
  bool _showingClip = false;
  String? _clipPath;
  String? _activePath;

  @override
  void initState() {
    super.initState();
    _initPlayer();
  }

  Future<void> _initPlayer() async {
    try {
      final fullFile = File(widget.video.filePath);
      if (!fullFile.existsSync()) {
        setState(() => _error = 'Video file not found on device.');
        return;
      }

      String pathToPlay = widget.video.filePath;
      if (widget.video.hasMatchedClip) {
        setState(() => _preparingClip = true);
        try {
          final tempDir = await getTemporaryDirectory();
          final outPath = p.join(
            tempDir.path,
            'qp_clip_${widget.video.id}_${widget.video.clipStartMs}_${widget.video.clipEndMs}.mp4',
          );
          if (File(outPath).existsSync() && File(outPath).lengthSync() > 1024) {
            _clipPath = outPath;
          } else {
            final trimmed = await _videoChannel.invokeMethod<String>(
              'trimVideoClip',
              {
                'videoPath': widget.video.filePath,
                'outputPath': outPath,
                'startMs': widget.video.clipStartMs!,
                'endMs': widget.video.clipEndMs!,
              },
            );
            if (trimmed != null &&
                trimmed.isNotEmpty &&
                File(trimmed).existsSync() &&
                File(trimmed).lengthSync() > 1024) {
              _clipPath = trimmed;
            }
          }
          if (_clipPath != null) {
            pathToPlay = _clipPath!;
            _showingClip = true;
          }
        } catch (_) {
          // Fall back to full video if native trim fails on an unusual codec.
          _clipPath = null;
          _showingClip = false;
        } finally {
          if (mounted) setState(() => _preparingClip = false);
        }
      }

      await _loadController(
        pathToPlay,
        seekToStartMs: (!_showingClip && widget.video.hasMatchedClip)
            ? widget.video.clipStartMs
            : null,
      );
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not play video: $e');
    }
  }

  Future<void> _loadController(String filePath, {int? seekToStartMs}) async {
    final prev = _controller;
    final ctrl = VideoPlayerController.file(File(filePath));
    await ctrl.initialize();
    if (seekToStartMs != null && seekToStartMs > 0) {
      await ctrl.seekTo(Duration(milliseconds: seekToStartMs));
    }
    await ctrl.setLooping(true);
    await ctrl.play();
    if (!mounted) {
      await ctrl.dispose();
      return;
    }
    ctrl.addListener(() {
      if (mounted) setState(() {});
    });
    setState(() {
      _controller = ctrl;
      _activePath = filePath;
    });
    await prev?.dispose();
  }

  Future<void> _switchSource(bool showClip) async {
    if (showClip == _showingClip) return;
    final target = showClip && _clipPath != null
        ? _clipPath!
        : widget.video.filePath;
    setState(() => _showingClip = showClip);
    await _loadController(target);
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _saveToGallery() async {
    final targetPath = _activePath ?? widget.video.filePath;
    setState(() => _saving = true);
    try {
      await Gal.putVideo(targetPath, album: 'QuickPic AI');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _showingClip
                  ? 'Matched clip saved to Gallery → QuickPic AI'
                  : 'Video saved to Gallery → QuickPic AI',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save video: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = _controller;
    final simPct = widget.video.bestSimilarity != null
        ? '${(widget.video.bestSimilarity!.clamp(0.0, 1.0) * 100).round()}% Face Match'
        : widget.video.effectiveOccasion;

    return Dialog(
      backgroundColor: const Color(0xFF0B132B),
      insetPadding: const EdgeInsets.all(14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
            child: Row(
              children: [
                const Icon(Icons.movie_rounded,
                    color: AppColors.electricBlue, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${widget.video.effectiveOccasion} • $simPct',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                      fontSize: 14,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded, color: Colors.white70),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
          ),
          if (widget.video.hasMatchedClip && _clipPath != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: ChoiceChip(
                      label: Text('Your Clip (${widget.video.formattedClipRange})'),
                      selected: _showingClip,
                      onSelected: (_) => _switchSource(true),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ChoiceChip(
                      label: Text('Full (${widget.video.formattedDuration})'),
                      selected: !_showingClip,
                      onSelected: (_) => _switchSource(false),
                    ),
                  ),
                ],
              ),
            ),
          AspectRatio(
            aspectRatio: ctrl != null && ctrl.value.isInitialized
                ? ctrl.value.aspectRatio.clamp(0.5, 1.8)
                : 16 / 9,
            child: Container(
              color: Colors.black,
              child: _error != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(
                          _error!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white70),
                        ),
                      ),
                    )
                  : _preparingClip || ctrl == null || !ctrl.value.isInitialized
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const CircularProgressIndicator(),
                              if (_preparingClip) ...[
                                const SizedBox(height: 10),
                                const Text(
                                  'Extracting your matched clip...',
                                  style: TextStyle(
                                    color: Colors.white70,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        )
                      : GestureDetector(
                          onTap: () {
                            if (ctrl.value.isPlaying) {
                              ctrl.pause();
                            } else {
                              ctrl.play();
                            }
                          },
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              VideoPlayer(ctrl),
                              if (!ctrl.value.isPlaying)
                                Container(
                                  padding: const EdgeInsets.all(14),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.55),
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(
                                    Icons.play_arrow_rounded,
                                    color: Colors.white,
                                    size: 40,
                                  ),
                                ),
                            ],
                          ),
                        ),
            ),
          ),
          if (ctrl != null && ctrl.value.isInitialized)
            VideoProgressIndicator(
              ctrl,
              allowScrubbing: true,
              colors: const VideoProgressColors(
                playedColor: AppColors.electricBlue,
                bufferedColor: Colors.white24,
                backgroundColor: Colors.white12,
              ),
            ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white24),
                    ),
                    onPressed: _saving ? null : _saveToGallery,
                    icon: const Icon(Icons.save_alt_rounded, size: 18),
                    label: Text(_saving ? 'Saving...' : 'Save'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () async {
                      final targetPath = _activePath ?? widget.video.filePath;
                      await Share.shareXFiles([XFile(targetPath)]);
                    },
                    icon: const Icon(Icons.share_rounded, size: 18),
                    label: const Text('Share'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
