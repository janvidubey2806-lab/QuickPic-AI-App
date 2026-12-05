import 'dart:convert';

class DetectedFaceEmbedding {
  final int faceIndex;
  final List<double> embedding;
  final double? left;
  final double? top;
  final double? width;
  final double? height;
  final double? similarityScore;
  final int? timestampMs;

  const DetectedFaceEmbedding({
    required this.faceIndex,
    required this.embedding,
    this.left,
    this.top,
    this.width,
    this.height,
    this.similarityScore,
    this.timestampMs,
  });
}

class ScannedPhotoModel {
  final String id;
  final String? deviceAssetId;
  final String filePath;
  final String? thumbnailPath;
  final String sha256;
  final int width;
  final int height;
  final int faceCount;
  final String occasion;
  final double occasionConfidence;
  final List<String> labels;
  final String? userCorrectedOccasion;
  final bool isMatchedUser;
  final double? bestSimilarity;
  final bool isRejectedMatch;
  final bool isFavorited;
  final String mediaType; // 'photo' or 'video'
  final int durationMs;
  final int? clipStartMs;
  final int? clipEndMs;
  final DateTime takenAt;
  final DateTime createdAt;

  const ScannedPhotoModel({
    required this.id,
    this.deviceAssetId,
    required this.filePath,
    this.thumbnailPath,
    required this.sha256,
    this.width = 0,
    this.height = 0,
    this.faceCount = 0,
    this.occasion = 'General',
    this.occasionConfidence = 0.0,
    this.labels = const [],
    this.userCorrectedOccasion,
    this.isMatchedUser = false,
    this.bestSimilarity,
    this.isRejectedMatch = false,
    this.isFavorited = false,
    this.mediaType = 'photo',
    this.durationMs = 0,
    this.clipStartMs,
    this.clipEndMs,
    required this.takenAt,
    required this.createdAt,
  });

  bool get isVideo => mediaType == 'video';

  bool get hasMatchedClip =>
      isVideo &&
      clipStartMs != null &&
      clipEndMs != null &&
      clipEndMs! > clipStartMs!;

  String get formattedClipRange {
    if (!hasMatchedClip) return formattedDuration;
    String fmt(int ms) {
      final totalSec = (ms / 1000).round();
      final mins = totalSec ~/ 60;
      final secs = totalSec % 60;
      return '$mins:${secs.toString().padLeft(2, '0')}';
    }
    return '${fmt(clipStartMs!)} - ${fmt(clipEndMs!)}';
  }

  String get formattedDuration {
    if (durationMs <= 0) return 'Video';
    final totalSec = (durationMs / 1000).round();
    final mins = totalSec ~/ 60;
    final secs = totalSec % 60;
    return '$mins:${secs.toString().padLeft(2, '0')}';
  }

  String get effectiveOccasion =>
      (userCorrectedOccasion != null && userCorrectedOccasion!.isNotEmpty)
          ? userCorrectedOccasion!
          : occasion;

  String get displayPath =>
      (thumbnailPath != null && thumbnailPath!.isNotEmpty)
          ? thumbnailPath!
          : filePath;

  double get aspectRatio {
    if (width <= 0 || height <= 0) return 0.85;
    return (width / height).clamp(0.58, 1.55);
  }

  ScannedPhotoModel copyWith({
    String? id,
    String? deviceAssetId,
    String? filePath,
    String? thumbnailPath,
    String? sha256,
    int? width,
    int? height,
    int? faceCount,
    String? occasion,
    double? occasionConfidence,
    List<String>? labels,
    String? userCorrectedOccasion,
    bool clearUserCorrectedOccasion = false,
    bool? isMatchedUser,
    double? bestSimilarity,
    bool? isRejectedMatch,
    bool? isFavorited,
    String? mediaType,
    int? durationMs,
    int? clipStartMs,
    int? clipEndMs,
    bool clearClipRange = false,
    DateTime? takenAt,
    DateTime? createdAt,
  }) {
    return ScannedPhotoModel(
      id: id ?? this.id,
      deviceAssetId: deviceAssetId ?? this.deviceAssetId,
      filePath: filePath ?? this.filePath,
      thumbnailPath: thumbnailPath ?? this.thumbnailPath,
      sha256: sha256 ?? this.sha256,
      width: width ?? this.width,
      height: height ?? this.height,
      faceCount: faceCount ?? this.faceCount,
      occasion: occasion ?? this.occasion,
      occasionConfidence: occasionConfidence ?? this.occasionConfidence,
      labels: labels ?? this.labels,
      userCorrectedOccasion: clearUserCorrectedOccasion
          ? null
          : (userCorrectedOccasion ?? this.userCorrectedOccasion),
      isMatchedUser: isMatchedUser ?? this.isMatchedUser,
      bestSimilarity: bestSimilarity ?? this.bestSimilarity,
      isRejectedMatch: isRejectedMatch ?? this.isRejectedMatch,
      isFavorited: isFavorited ?? this.isFavorited,
      mediaType: mediaType ?? this.mediaType,
      durationMs: durationMs ?? this.durationMs,
      clipStartMs: clearClipRange ? null : (clipStartMs ?? this.clipStartMs),
      clipEndMs: clearClipRange ? null : (clipEndMs ?? this.clipEndMs),
      takenAt: takenAt ?? this.takenAt,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, dynamic> toDbMap() {
    return {
      'id': id,
      'device_asset_id': deviceAssetId,
      'file_path': filePath,
      'thumbnail_path': thumbnailPath,
      'sha256': sha256,
      'width': width,
      'height': height,
      'face_count': faceCount,
      'occasion': occasion,
      'occasion_confidence': occasionConfidence,
      'labels_json': jsonEncode(labels),
      'user_corrected_occasion': userCorrectedOccasion,
      'is_matched_user': isMatchedUser ? 1 : 0,
      'best_similarity': bestSimilarity,
      'is_rejected_match': isRejectedMatch ? 1 : 0,
      'is_favorited': isFavorited ? 1 : 0,
      'media_type': mediaType,
      'duration_ms': durationMs,
      'clip_start_ms': clipStartMs,
      'clip_end_ms': clipEndMs,
      'taken_at': takenAt.toIso8601String(),
      'created_at': createdAt.toIso8601String(),
    };
  }

  factory ScannedPhotoModel.fromDbMap(Map<String, dynamic> map) {
    List<String> decodedLabels = [];
    final rawLabels = map['labels_json']?.toString();
    if (rawLabels != null && rawLabels.isNotEmpty) {
      try {
        decodedLabels = (jsonDecode(rawLabels) as List)
            .map((e) => e.toString())
            .toList();
      } catch (_) {}
    }

    return ScannedPhotoModel(
      id: map['id'].toString(),
      deviceAssetId: map['device_asset_id']?.toString(),
      filePath: map['file_path'].toString(),
      thumbnailPath: map['thumbnail_path']?.toString(),
      sha256: map['sha256']?.toString() ?? '',
      width: map['width'] as int? ?? 0,
      height: map['height'] as int? ?? 0,
      faceCount: map['face_count'] as int? ?? 0,
      occasion: map['occasion']?.toString() ?? 'General',
      occasionConfidence:
          (map['occasion_confidence'] as num?)?.toDouble() ?? 0.0,
      labels: decodedLabels,
      userCorrectedOccasion: map['user_corrected_occasion']?.toString(),
      isMatchedUser: (map['is_matched_user'] as int? ?? 0) == 1,
      bestSimilarity: (map['best_similarity'] as num?)?.toDouble(),
      isRejectedMatch: (map['is_rejected_match'] as int? ?? 0) == 1,
      isFavorited: (map['is_favorited'] as int? ?? 0) == 1,
      mediaType: map['media_type']?.toString() ?? 'photo',
      durationMs: map['duration_ms'] as int? ?? 0,
      clipStartMs: map['clip_start_ms'] as int?,
      clipEndMs: map['clip_end_ms'] as int?,
      takenAt: DateTime.tryParse(map['taken_at']?.toString() ?? '') ??
          DateTime.now(),
      createdAt: DateTime.tryParse(map['created_at']?.toString() ?? '') ??
          DateTime.now(),
    );
  }
}
