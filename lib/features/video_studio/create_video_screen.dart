import 'dart:async';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';
import '../../core/constants/app_colors.dart';
import '../../models/music_recommendation_model.dart';
import '../../models/scanned_photo_model.dart';
import '../../models/video_project_model.dart';
import '../../providers/admin_provider.dart';
import '../../providers/app_state_provider.dart';
import '../../providers/core_providers.dart';
import '../../services/music_catalog_service.dart';
import '../../services/youtube_music_service.dart';
import '../../shared/widgets/gradient_button.dart';
import '../../shared/widgets/smart_image.dart';

class CreateVideoScreen extends ConsumerStatefulWidget {
  final String? preselectedOccasion;

  const CreateVideoScreen({super.key, this.preselectedOccasion});

  @override
  ConsumerState<CreateVideoScreen> createState() => _CreateVideoScreenState();
}

class _CreateVideoScreenState extends ConsumerState<CreateVideoScreen> {
  final _titleCtrl = TextEditingController(text: 'QuickPic Memory');
  final _captionCtrl = TextEditingController();
  final _dateCtrl = TextEditingController(
    text: DateFormat('MMMM yyyy').format(DateTime.now()),
  );

  final List<String> _selectedPhotoIds = [];
  String _template = 'slideshow';
  String _transition = 'fade';
  double _durationSec = 2.6;
  int _resolution = 720;
  MusicTrackModel? _selectedTrack;
  MusicTrackModel? _customAudioTrack;
  String? _playingTrackId;
  bool _initializedDefaults = false;

  final _ytQueryCtrl = TextEditingController();
  List<YouTubeSongResult> _ytSongs = const [];
  bool _ytLoading = false;
  String? _ytError;

  bool _rendering = false;
  double _renderProgress = 0;
  StreamSubscription<double>? _progressSub;

  VideoPlayerController? _videoCtrl;
  VideoProjectModel? _activePreviewProject;

  @override
  void initState() {
    super.initState();
    final occ = widget.preselectedOccasion;
    if (occ != null && occ.isNotEmpty) {
      _titleCtrl.text = '$occ Memories';
      _template = switch (occ.toLowerCase()) {
        'birthday' => 'birthday',
        'anniversary' => 'anniversary',
        'wedding' => 'wedding',
        'travel' => 'travel',
        'family' => 'family',
        _ => 'slideshow',
      };
    }
    final tracks = ref
        .read(musicCatalogServiceProvider)
        .recommendForOccasion(occ ?? 'General');
    if (tracks.isNotEmpty) {
      _selectedTrack = tracks.first;
    }
    _ytQueryCtrl.text =
        YouTubeMusicService.suggestQueryForOccasion(occ ?? _template);
  }

  @override
  void dispose() {
    _progressSub?.cancel();
    _videoCtrl?.dispose();
    _titleCtrl.dispose();
    _captionCtrl.dispose();
    _dateCtrl.dispose();
    _ytQueryCtrl.dispose();
    super.dispose();
  }

  Future<void> _searchYouTubeSongs([String? overrideQuery]) async {
    final query = (overrideQuery ?? _ytQueryCtrl.text).trim();
    if (overrideQuery != null) {
      _ytQueryCtrl.text = overrideQuery;
    }
    if (query.isEmpty) {
      setState(() => _ytError = 'Enter a song name or mood to search YouTube.');
      return;
    }
    setState(() {
      _ytLoading = true;
      _ytError = null;
    });
    try {
      final results =
          await ref.read(youtubeMusicServiceProvider).searchSongs(query);
      if (!mounted) return;
      setState(() {
        _ytSongs = results;
        if (results.isEmpty) {
          _ytError = 'No songs found for "$query".';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _ytError = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _ytLoading = false);
    }
  }

  Future<void> _pickLocalAudioFile() async {
    final res = await FilePicker.platform.pickFiles(type: FileType.audio);
    final filePath = res?.files.single.path;
    if (filePath == null || filePath.isEmpty) return;

    final track = MusicTrackModel(
      id: 'custom_local_${DateTime.now().millisecondsSinceEpoch}',
      title: p.basenameWithoutExtension(filePath),
      artist: 'Device Audio',
      language: 'Local File',
      mood: 'Custom Song',
      durationSeconds: 30,
      assetPath: filePath,
      occasions: const ['General'],
      description: filePath,
    );
    setState(() {
      _customAudioTrack = track;
      _selectedTrack = track;
    });
  }

  void _syncDefaults(List<ScannedPhotoModel> matched) {
    if (_initializedDefaults || matched.isEmpty) return;
    _initializedDefaults = true;
    final occ = widget.preselectedOccasion;
    final filtered = (occ != null && occ.isNotEmpty && occ != 'All')
        ? matched.where((p) => p.effectiveOccasion == occ).toList()
        : matched;
    final source = filtered.isNotEmpty ? filtered : matched;
    _selectedPhotoIds.addAll(source.take(6).map((p) => p.id));
  }

  Future<void> _openVideoPreview(VideoProjectModel project) async {
    await _videoCtrl?.dispose();
    final file = File(project.outputVideoPath);
    if (!file.existsSync()) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Video file missing from local storage.')),
        );
      }
      return;
    }
    final ctrl = VideoPlayerController.file(file);
    await ctrl.initialize();
    await ctrl.setLooping(true);
    await ctrl.play();
    if (!mounted) {
      await ctrl.dispose();
      return;
    }
    setState(() {
      _videoCtrl = ctrl;
      _activePreviewProject = project;
    });
  }

  Future<void> _generateVideo(List<ScannedPhotoModel> matched) async {
    final chosen =
        matched.where((p) => _selectedPhotoIds.contains(p.id)).toList();
    if (chosen.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select at least 1 photo first.')),
      );
      return;
    }

    await ref.read(musicCatalogServiceProvider).stopPreview();
    setState(() {
      _playingTrackId = null;
      _rendering = true;
      _renderProgress = 0.02;
    });

    final creator = ref.read(videoCreatorServiceProvider);
    await _progressSub?.cancel();
    _progressSub = creator.progressStream.listen((p) {
      if (mounted) setState(() => _renderProgress = p);
    });

    try {
      final project = await creator.createMemoryVideo(
        photoPaths: chosen.map((p) => p.filePath).toList(),
        title: _titleCtrl.text,
        caption: _captionCtrl.text,
        dateText: _dateCtrl.text,
        template: _template,
        transition: _transition,
        durationSec: _durationSec,
        musicTrack: _selectedTrack,
        resolution: _resolution,
      );
      ref.invalidate(videoProjectsProvider);
      await ref.read(userSessionProvider.notifier).refreshStats();
      if (!mounted) return;
      await _openVideoPreview(project);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('MP4 memory video generated & saved locally!'),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Video creation failed: $e')),
        );
      }
    } finally {
      await _progressSub?.cancel();
      if (mounted) setState(() => _rendering = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final photosAsync = ref.watch(myPhotosProvider);
    final videosAsync = ref.watch(videoProjectsProvider);
    final music = ref.watch(musicCatalogServiceProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Create Memory Video'),
      ),
      body: photosAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => Center(child: Text('Error: $err')),
        data: (matchedPhotos) {
          _syncDefaults(matchedPhotos);
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 110),
            children: [
              if (_videoCtrl != null &&
                  _videoCtrl!.value.isInitialized &&
                  _activePreviewProject != null) ...[
                Card(
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AspectRatio(
                        aspectRatio: _videoCtrl!.value.aspectRatio,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            VideoPlayer(_videoCtrl!),
                            Positioned(
                              bottom: 10,
                              right: 10,
                              child: FloatingActionButton.small(
                                heroTag: 'play_pause_video',
                                onPressed: () {
                                  setState(() {
                                    if (_videoCtrl!.value.isPlaying) {
                                      _videoCtrl!.pause();
                                    } else {
                                      _videoCtrl!.play();
                                    }
                                  });
                                },
                                child: Icon(
                                  _videoCtrl!.value.isPlaying
                                      ? Icons.pause_rounded
                                      : Icons.play_arrow_rounded,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _activePreviewProject!.title,
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 16,
                              ),
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                Expanded(
                                  child: FilledButton.icon(
                                    onPressed: () async {
                                      try {
                                        await ref
                                            .read(videoCreatorServiceProvider)
                                            .exportToGallery(
                                                _activePreviewProject!);
                                        ref.invalidate(videoProjectsProvider);
                                        if (context.mounted) {
                                          ScaffoldMessenger.of(context)
                                              .showSnackBar(
                                            const SnackBar(
                                              content: Text(
                                                'Saved MP4 to Gallery → QuickPic Memories',
                                              ),
                                            ),
                                          );
                                        }
                                      } catch (e) {
                                        if (context.mounted) {
                                          ScaffoldMessenger.of(context)
                                              .showSnackBar(
                                            SnackBar(
                                              content: Text('Export failed: $e'),
                                            ),
                                          );
                                        }
                                      }
                                    },
                                    icon: const Icon(Icons.save_alt_rounded,
                                        size: 18),
                                    label: const Text('Save Video'),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                OutlinedButton.icon(
                                  onPressed: () => Share.shareXFiles([
                                    XFile(
                                        _activePreviewProject!.outputVideoPath),
                                  ]),
                                  icon: const Icon(Icons.share_rounded,
                                      size: 18),
                                  label: const Text('Share'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
              ],
              Text(
                '1. Select Photos (${_selectedPhotoIds.length} chosen)',
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              if (matchedPhotos.isEmpty)
                const Card(
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: Text(
                      'No matched photos yet. Scan your device photos first to unlock video creation.',
                    ),
                  ),
                )
              else
                SizedBox(
                  height: 104,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: matchedPhotos.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (_, idx) {
                      final photo = matchedPhotos[idx];
                      final isSelected = _selectedPhotoIds.contains(photo.id);
                      return GestureDetector(
                        onTap: _rendering
                            ? null
                            : () {
                                setState(() {
                                  if (isSelected) {
                                    _selectedPhotoIds.remove(photo.id);
                                  } else {
                                    _selectedPhotoIds.add(photo.id);
                                  }
                                });
                              },
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          width: 88,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            border: isSelected
                                ? Border.all(
                                    color: AppColors.electricBlue, width: 3)
                                : null,
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              SmartImage(
                                source: photo.displayPath,
                                cacheWidth: 240,
                              ),
                              Positioned(
                                top: 5,
                                right: 5,
                                child: CircleAvatar(
                                  radius: 11,
                                  backgroundColor: isSelected
                                      ? AppColors.electricBlue
                                      : Colors.black54,
                                  child: Icon(
                                    isSelected
                                        ? Icons.check
                                        : Icons.add_rounded,
                                    size: 14,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              const SizedBox(height: 18),
              Text(
                '2. Template & Motion',
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final tpl in const [
                    ('birthday', 'Birthday Memories'),
                    ('anniversary', 'Anniversary Memories'),
                    ('wedding', 'Wedding Memories'),
                    ('travel', 'Travel Memories'),
                    ('family', 'Family Memories'),
                    ('slideshow', 'General Slideshow'),
                  ])
                    ChoiceChip(
                      label: Text(tpl.$2),
                      selected: _template == tpl.$1,
                      onSelected: _rendering
                          ? null
                          : (_) => setState(() => _template = tpl.$1),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: [
                  for (final tr in const [
                    ('fade', 'Fade'),
                    ('slide', 'Slide'),
                    ('zoom', 'Ken Burns Zoom'),
                  ])
                    ChoiceChip(
                      label: Text(tr.$2),
                      selected: _transition == tr.$1,
                      onSelected: _rendering
                          ? null
                          : (_) => setState(() => _transition = tr.$1),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  const Text('Photo Duration: '),
                  Expanded(
                    child: Slider(
                      value: _durationSec,
                      min: 1.8,
                      max: 4.5,
                      divisions: 9,
                      label: '${_durationSec.toStringAsFixed(1)}s',
                      onChanged: _rendering
                          ? null
                          : (v) => setState(() => _durationSec = v),
                    ),
                  ),
                  Text('${_durationSec.toStringAsFixed(1)}s'),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  const Text('Resolution: '),
                  const SizedBox(width: 8),
                  Expanded(
                    child: SegmentedButton<int>(
                      segments: const [
                        ButtonSegment(value: 480, label: Text('480p')),
                        ButtonSegment(value: 720, label: Text('720p HD')),
                        ButtonSegment(value: 1080, label: Text('1080p')),
                      ],
                      selected: {_resolution},
                      onSelectionChanged: _rendering
                          ? null
                          : (s) {
                              if (s.isNotEmpty) {
                                setState(() => _resolution = s.first);
                              }
                            },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                '3. Title & Details',
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _titleCtrl,
                enabled: !_rendering,
                decoration: const InputDecoration(
                  labelText: 'Video Title',
                  prefixIcon: Icon(Icons.title_rounded),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _captionCtrl,
                      enabled: !_rendering,
                      decoration: const InputDecoration(
                        labelText: 'Subtitle / Caption (optional)',
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _dateCtrl,
                      enabled: !_rendering,
                      decoration: const InputDecoration(
                        labelText: 'Date Label',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                '4. Offline Soundtrack',
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              Card(
                child: Builder(
                  builder: (context) {
                    final baseTracks =
                        ref.watch(adminMusicMetadataProvider).valueOrNull ??
                            MusicCatalogService.tracks;
                    final availableTracks = [
                      if (_customAudioTrack != null) _customAudioTrack!,
                      ...baseTracks,
                    ];
                    return RadioGroup<String?>(
                      groupValue: _selectedTrack?.id,
                      onChanged: (id) {
                        if (_rendering) return;
                        setState(() {
                          _selectedTrack = id == null
                              ? null
                              : music.findById(id, availableTracks);
                        });
                      },
                      child: Column(
                        children: [
                          const RadioListTile<String?>(
                            title: Text('No Music (Silent Video)'),
                            value: null,
                          ),
                          ...availableTracks.map((track) {
                            final playing = _playingTrackId == track.id;
                            return RadioListTile<String?>(
                              title: Text(track.title),
                              subtitle: Text(
                                '${track.mood} • ${track.language} • ${track.formattedDuration}',
                              ),
                              value: track.id,
                              secondary: IconButton(
                                icon: Icon(
                                  playing
                                      ? Icons.pause_circle_filled_rounded
                                      : Icons.play_circle_outline_rounded,
                                ),
                                onPressed: () async {
                                  await music.togglePreview(track);
                                  setState(() {
                                    _playingTrackId = music.currentlyPlayingId;
                                  });
                                },
                              ),
                            );
                          }),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                            child: OutlinedButton.icon(
                              onPressed:
                                  _rendering ? null : _pickLocalAudioFile,
                              icon: const Icon(Icons.audio_file_rounded),
                              label: const Text(
                                'Use Song from Device (MP3 / M4A / WAV)',
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'YouTube Song Finder',
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _ytQueryCtrl,
                              textInputAction: TextInputAction.search,
                              onSubmitted: (_) => _searchYouTubeSongs(),
                              decoration: const InputDecoration(
                                labelText: 'Search YouTube Songs',
                                hintText: 'e.g. Arijit Singh, Birthday, Lofi',
                                prefixIcon: Icon(Icons.music_note_rounded),
                                isDense: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton.icon(
                            onPressed:
                                _ytLoading ? null : () => _searchYouTubeSongs(),
                            icon: const Icon(Icons.search_rounded, size: 18),
                            label: const Text('Fetch'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final preset in const [
                            ('Birthday', 'happy birthday celebration song'),
                            ('Wedding', 'romantic wedding song'),
                            ('Travel', 'upbeat travel road trip song'),
                            ('Family', 'warm family memories song'),
                            ('Lofi', 'chill lofi instrumental beat'),
                          ])
                            ActionChip(
                              label: Text(preset.$1),
                              onPressed: _ytLoading
                                  ? null
                                  : () => _searchYouTubeSongs(preset.$2),
                            ),
                        ],
                      ),
                      if (_ytLoading) ...[
                        const SizedBox(height: 12),
                        const LinearProgressIndicator(),
                      ],
                      if (_ytError != null) ...[
                        const SizedBox(height: 10),
                        Text(
                          _ytError!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                            fontSize: 12,
                          ),
                        ),
                      ],
                      if (_ytSongs.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        for (final song in _ytSongs)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: song.thumbnailUrl.isNotEmpty
                                  ? Image.network(
                                      song.thumbnailUrl,
                                      width: 56,
                                      height: 42,
                                      fit: BoxFit.cover,
                                      errorBuilder: (_, _, _) => Container(
                                        width: 56,
                                        height: 42,
                                        color: Colors.black26,
                                        child: const Icon(
                                          Icons.music_note_rounded,
                                        ),
                                      ),
                                    )
                                  : Container(
                                      width: 56,
                                      height: 42,
                                      color: Colors.black26,
                                      child:
                                          const Icon(Icons.music_note_rounded),
                                    ),
                            ),
                            title: Text(
                              song.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              song.durationLabel.isNotEmpty
                                  ? '${song.channelTitle} • ${song.durationLabel}'
                                  : song.channelTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: IconButton(
                              tooltip: 'Open in YouTube',
                              icon: const Icon(
                                Icons.play_circle_fill_rounded,
                                color: Colors.redAccent,
                              ),
                              onPressed: () async {
                                try {
                                  await ref
                                      .read(youtubeMusicServiceProvider)
                                      .openInYouTube(song);
                                } catch (e) {
                                  if (!context.mounted) return;
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text('Could not open YouTube: $e'),
                                    ),
                                  );
                                }
                              },
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),
              if (_rendering) ...[
                LinearProgressIndicator(
                  value: _renderProgress > 0 ? _renderProgress : null,
                  minHeight: 8,
                  borderRadius: BorderRadius.circular(99),
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Rendering MP4 on-device (${(_renderProgress * 100).round()}%)...',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    TextButton(
                      onPressed: () => ref
                          .read(videoCreatorServiceProvider)
                          .cancelActiveRender(),
                      child: const Text('Cancel'),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
              ],
              GradientButton(
                label: 'Generate Memory Video (MP4)',
                icon: Icons.movie_filter_rounded,
                isLoading: _rendering,
                onPressed: matchedPhotos.isEmpty
                    ? null
                    : () => _generateVideo(matchedPhotos),
              ),
              const SizedBox(height: 24),
              Text(
                'Saved Memory Videos',
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              videosAsync.when(
                loading: () => const CircularProgressIndicator(),
                error: (e, _) => Text('Could not load saved videos: $e'),
                data: (projects) {
                  if (projects.isEmpty) {
                    return const Text('No generated videos yet.');
                  }
                  return Column(
                    children: projects.map((proj) {
                      return Card(
                        margin: const EdgeInsets.only(bottom: 10),
                        child: ListTile(
                          leading: Container(
                            width: 48,
                            height: 48,
                            decoration: BoxDecoration(
                              gradient: AppColors.brandGradient,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Icon(
                              Icons.play_arrow_rounded,
                              color: Colors.white,
                            ),
                          ),
                          title: Text(
                            proj.title,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          subtitle: Text(
                            '${proj.photoPaths.length} photos • ${proj.template}${proj.exportedToGallery ? ' • Saved to Gallery' : ''}',
                          ),
                          onTap: () => _openVideoPreview(proj),
                          trailing: IconButton(
                            icon: const Icon(Icons.delete_outline_rounded),
                            onPressed: () async {
                              await ref
                                  .read(localDbServiceProvider)
                                  .deleteVideoProject(proj.id);
                              ref.invalidate(videoProjectsProvider);
                              await ref
                                  .read(userSessionProvider.notifier)
                                  .refreshStats();
                            },
                          ),
                        ),
                      );
                    }).toList(),
                  );
                },
              ),
            ],
          );
        },
      ),
    );
  }
}
