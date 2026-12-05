import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../models/music_recommendation_model.dart';
import '../models/video_project_model.dart';
import 'local_db_service.dart';
import 'music_catalog_service.dart';

/// Renders genuine playable `.mp4` memory videos strictly on-device via Android
/// `MediaCodec` + `MediaMuxer` platform channels, saves metadata to SQLite, and
/// exports finished videos to the Android Gallery (`Gal`).
class VideoCreatorService {
  static const _methodChannel =
      MethodChannel('com.quickpic.smartphoto/video_encoder');
  static const _progressChannel =
      EventChannel('com.quickpic.smartphoto/video_progress');

  final LocalDataStore _db;
  final MusicCatalogService _music;

  VideoCreatorService(this._db, this._music);

  Stream<double> get progressStream {
    return _progressChannel
        .receiveBroadcastStream()
        .map((event) => (event is num) ? event.toDouble().clamp(0.0, 1.0) : 0.0);
  }

  Future<void> cancelActiveRender() async {
    try {
      await _methodChannel.invokeMethod('cancelVideo');
    } catch (_) {}
  }

  Future<VideoProjectModel> createMemoryVideo({
    required List<String> photoPaths,
    required String title,
    required String caption,
    required String dateText,
    required String template,
    required String transition,
    required double durationSec,
    MusicTrackModel? musicTrack,
    int resolution = 720,
  }) async {
    if (photoPaths.isEmpty) {
      throw Exception('Select at least 1 photo to create a memory video.');
    }

    final existingPaths =
        photoPaths.where((path) => File(path).existsSync()).toList();
    if (existingPaths.isEmpty) {
      throw Exception('Selected photo files are missing from device storage.');
    }

    final appDir = await getApplicationSupportDirectory();
    final videosDir = Directory(p.join(appDir.path, 'videos'));
    if (!videosDir.existsSync()) {
      videosDir.createSync(recursive: true);
    }

    final id = 'vid_${DateTime.now().millisecondsSinceEpoch}';
    final outputPath = p.join(videosDir.path, '$id.mp4');

    String? tempAudioPath;
    if (musicTrack != null) {
      tempAudioPath = await _music.materializeToTempFile(musicTrack);
    }

    final (vidW, vidH) = switch (resolution) {
      480 => (480, 854),
      1080 => (1080, 1920),
      _ => (720, 1280),
    };

    final resultPath = await _methodChannel.invokeMethod<String>(
      'generateVideo',
      {
        'photoPaths': existingPaths,
        'title': title.trim().isEmpty ? 'QuickPic Memory' : title.trim(),
        'caption': caption.trim(),
        'dateText': dateText.trim(),
        'template': template,
        'transition': transition,
        'durationSec': durationSec,
        'audioPath': tempAudioPath,
        'outputPath': outputPath,
        'width': vidW,
        'height': vidH,
      },
    );

    final finalPath = resultPath ?? outputPath;
    if (!File(finalPath).existsSync()) {
      throw Exception('Video encoder did not produce output file.');
    }

    final project = VideoProjectModel(
      id: id,
      title: title.trim().isEmpty ? 'QuickPic Memory' : title.trim(),
      caption: caption.trim(),
      dateText: dateText.trim(),
      template: template,
      transition: transition,
      durationSec: durationSec,
      musicTrackId: musicTrack?.id,
      photoPaths: existingPaths,
      outputVideoPath: finalPath,
      exportedToGallery: false,
      createdAt: DateTime.now(),
    );

    await _db.saveVideoProject(project);
    return project;
  }

  Future<void> exportToGallery(VideoProjectModel project) async {
    final file = File(project.outputVideoPath);
    if (!file.existsSync()) {
      throw Exception('Video file no longer exists on device.');
    }
    await Gal.putVideo(project.outputVideoPath, album: 'QuickPic Memories');
    await _db.markVideoExported(project.id);
  }
}
