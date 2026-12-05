import 'dart:io';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../models/music_recommendation_model.dart';

/// Offline bundled royalty-free music catalog & local audio preview player.
class MusicCatalogService {
  static const List<MusicTrackModel> tracks = [
    MusicTrackModel(
      id: 'birthday_celebration',
      title: 'Joyful Sparkles',
      artist: 'QuickPic Studio',
      language: 'Instrumental',
      mood: 'Upbeat & Festive',
      durationSeconds: 12,
      assetPath: 'assets/audio/birthday_celebration.wav',
      occasions: ['Birthday', 'Other Celebrations'],
      description: 'Cheerful marimba-style birthday melody for party highlights.',
    ),
    MusicTrackModel(
      id: 'anniversary_romance',
      title: 'Golden Years',
      artist: 'QuickPic Studio',
      language: 'Instrumental',
      mood: 'Tender & Romantic',
      durationSeconds: 13,
      assetPath: 'assets/audio/anniversary_romance.wav',
      occasions: ['Anniversary', 'Wedding'],
      description: 'Warm acoustic progression curated for anniversary celebrations.',
    ),
    MusicTrackModel(
      id: 'wedding_romance',
      title: 'Forever Waltz',
      artist: 'QuickPic Studio',
      language: 'Instrumental',
      mood: 'Warm & Romantic',
      durationSeconds: 14,
      assetPath: 'assets/audio/wedding_romance.wav',
      occasions: ['Wedding', 'Anniversary', 'Family'],
      description: 'Soft harmonic chords suited for wedding ceremonies & portraits.',
    ),
    MusicTrackModel(
      id: 'travel_adventure',
      title: 'Open Horizon',
      artist: 'QuickPic Studio',
      language: 'Instrumental',
      mood: 'Inspiring & Bright',
      durationSeconds: 13,
      assetPath: 'assets/audio/travel_adventure.wav',
      occasions: ['Travel', 'General'],
      description: 'Uplifting rhythm designed for road trips, beaches & scenic reels.',
    ),
    MusicTrackModel(
      id: 'family_warmth',
      title: 'Golden Evening',
      artist: 'QuickPic Studio',
      language: 'Instrumental',
      mood: 'Nostalgic & Cohesive',
      durationSeconds: 15,
      assetPath: 'assets/audio/family_warmth.wav',
      occasions: ['Family', 'Birthday', 'Other Celebrations', 'General'],
      description: 'Gentle acoustic feel for family reunions and home memories.',
    ),
    MusicTrackModel(
      id: 'classic_memories',
      title: 'Timeless Montage',
      artist: 'QuickPic Studio',
      language: 'Instrumental',
      mood: 'Calm & Cinematic',
      durationSeconds: 18,
      assetPath: 'assets/audio/classic_memories.wav',
      occasions: ['General', 'Other Celebrations', 'Wedding', 'Travel', 'Family'],
      description: 'Versatile ambient piano progression that fits any slideshow.',
    ),
  ];

  AudioPlayer? _player;
  String? _currentlyPlayingId;

  String? get currentlyPlayingId => _currentlyPlayingId;

  AudioPlayer _ensurePlayer() {
    return _player ??= AudioPlayer();
  }

  MusicTrackModel? findById(String? id, [List<MusicTrackModel>? customCatalog]) {
    if (id == null) return null;
    for (final t in (customCatalog ?? tracks)) {
      if (t.id == id) return t;
    }
    return null;
  }

  /// Returns tracks sorted with best matches for [occasion] first.
  List<MusicTrackModel> recommendForOccasion(
    String? occasion, {
    List<MusicTrackModel>? customCatalog,
  }) {
    final normalized = (occasion ?? 'General').trim();
    final copy = List<MusicTrackModel>.from(customCatalog ?? tracks);
    copy.sort((a, b) {
      final aPrimary = a.occasions.isNotEmpty && a.occasions.first == normalized;
      final bPrimary = b.occasions.isNotEmpty && b.occasions.first == normalized;
      if (aPrimary != bPrimary) return aPrimary ? -1 : 1;
      final aHas = a.occasions.contains(normalized);
      final bHas = b.occasions.contains(normalized);
      if (aHas != bHas) return aHas ? -1 : 1;
      return 0;
    });
    return copy;
  }

  Future<void> togglePreview(MusicTrackModel track) async {
    final player = _ensurePlayer();
    if (_currentlyPlayingId == track.id && player.playing) {
      await stopPreview();
      return;
    }
    await player.stop();
    if (!track.assetPath.startsWith('assets/') &&
        File(track.assetPath).existsSync()) {
      await player.setFilePath(track.assetPath);
    } else {
      await player.setAsset(track.assetPath);
    }
    await player.setLoopMode(LoopMode.one);
    _currentlyPlayingId = track.id;
    await player.play();
  }

  Future<void> stopPreview() async {
    _currentlyPlayingId = null;
    await _player?.stop();
  }

  /// Copies bundled WAV asset to a temporary file readable by native MediaExtractor,
  /// or returns an existing local audio file path directly.
  Future<String> materializeToTempFile(MusicTrackModel track) async {
    if (!track.assetPath.startsWith('assets/') &&
        File(track.assetPath).existsSync()) {
      return track.assetPath;
    }
    final data = await rootBundle.load(track.assetPath);
    final tempDir = await getTemporaryDirectory();
    final outPath = p.join(tempDir.path, 'qp_audio_${track.id}.wav');
    final bytes = data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    );
    await File(outPath).writeAsBytes(bytes, flush: true);
    return outPath;
  }

  Future<void> dispose() async {
    await _player?.dispose();
    _player = null;
  }
}
