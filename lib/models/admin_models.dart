import 'dart:convert';

class AdminAccountModel {
  final String id;
  final String username;
  final bool mustChangePassword;
  final DateTime createdAt;
  final DateTime updatedAt;

  const AdminAccountModel({
    required this.id,
    required this.username,
    required this.mustChangePassword,
    required this.createdAt,
    required this.updatedAt,
  });

  factory AdminAccountModel.fromDbMap(Map<String, dynamic> map) {
    return AdminAccountModel(
      id: map['id'].toString(),
      username: map['username'].toString(),
      mustChangePassword: (map['must_change_password'] as int? ?? 0) == 1,
      createdAt: DateTime.tryParse(map['created_at']?.toString() ?? '') ??
          DateTime.now(),
      updatedAt: DateTime.tryParse(map['updated_at']?.toString() ?? '') ??
          DateTime.now(),
    );
  }
}

class AdminCategoryModel {
  final String id;
  final String name;
  final String description;
  final bool isDefault;
  final int photoCount;
  final DateTime createdAt;

  const AdminCategoryModel({
    required this.id,
    required this.name,
    required this.description,
    this.isDefault = false,
    this.photoCount = 0,
    required this.createdAt,
  });

  AdminCategoryModel copyWith({
    String? name,
    String? description,
    bool? isDefault,
    int? photoCount,
  }) {
    return AdminCategoryModel(
      id: id,
      name: name ?? this.name,
      description: description ?? this.description,
      isDefault: isDefault ?? this.isDefault,
      photoCount: photoCount ?? this.photoCount,
      createdAt: createdAt,
    );
  }

  Map<String, dynamic> toDbMap() {
    return {
      'id': id,
      'name': name,
      'description': description,
      'is_default': isDefault ? 1 : 0,
      'created_at': createdAt.toIso8601String(),
    };
  }

  factory AdminCategoryModel.fromDbMap(Map<String, dynamic> map, {int photoCount = 0}) {
    return AdminCategoryModel(
      id: map['id'].toString(),
      name: map['name'].toString(),
      description: map['description']?.toString() ?? '',
      isDefault: (map['is_default'] as int? ?? 0) == 1,
      photoCount: photoCount,
      createdAt: DateTime.tryParse(map['created_at']?.toString() ?? '') ??
          DateTime.now(),
    );
  }
}

class ManagedPhotoModel {
  final String id;
  final String filePath;
  final String? thumbnailPath;
  final String sha256;
  final String title;
  final String description;
  final String categoryName;
  final String aiOccasion;
  final double aiConfidence;
  final List<String> tags;
  final int faceCount;
  final String mediaType;
  final int durationMs;
  final DateTime createdAt;

  const ManagedPhotoModel({
    required this.id,
    required this.filePath,
    this.thumbnailPath,
    required this.sha256,
    required this.title,
    this.description = '',
    required this.categoryName,
    this.aiOccasion = 'General',
    this.aiConfidence = 0.0,
    this.tags = const [],
    this.faceCount = 0,
    this.mediaType = 'photo',
    this.durationMs = 0,
    required this.createdAt,
  });

  bool get isVideo => mediaType == 'video';

  String get displayPath =>
      (thumbnailPath != null && thumbnailPath!.isNotEmpty)
          ? thumbnailPath!
          : filePath;

  ManagedPhotoModel copyWith({
    String? title,
    String? description,
    String? categoryName,
    String? aiOccasion,
    double? aiConfidence,
    List<String>? tags,
    int? faceCount,
    String? mediaType,
    int? durationMs,
  }) {
    return ManagedPhotoModel(
      id: id,
      filePath: filePath,
      thumbnailPath: thumbnailPath,
      sha256: sha256,
      title: title ?? this.title,
      description: description ?? this.description,
      categoryName: categoryName ?? this.categoryName,
      aiOccasion: aiOccasion ?? this.aiOccasion,
      aiConfidence: aiConfidence ?? this.aiConfidence,
      tags: tags ?? this.tags,
      faceCount: faceCount ?? this.faceCount,
      mediaType: mediaType ?? this.mediaType,
      durationMs: durationMs ?? this.durationMs,
      createdAt: createdAt,
    );
  }

  Map<String, dynamic> toDbMap() {
    return {
      'id': id,
      'file_path': filePath,
      'thumbnail_path': thumbnailPath,
      'sha256': sha256,
      'title': title,
      'description': description,
      'category_name': categoryName,
      'ai_occasion': aiOccasion,
      'ai_confidence': aiConfidence,
      'tags_json': jsonEncode(tags),
      'face_count': faceCount,
      'media_type': mediaType,
      'duration_ms': durationMs,
      'created_at': createdAt.toIso8601String(),
    };
  }

  factory ManagedPhotoModel.fromDbMap(Map<String, dynamic> map) {
    List<String> decodedTags = [];
    final raw = map['tags_json']?.toString();
    if (raw != null && raw.isNotEmpty) {
      try {
        decodedTags = (jsonDecode(raw) as List).map((e) => e.toString()).toList();
      } catch (_) {}
    }
    return ManagedPhotoModel(
      id: map['id'].toString(),
      filePath: map['file_path'].toString(),
      thumbnailPath: map['thumbnail_path']?.toString(),
      sha256: map['sha256'].toString(),
      title: map['title']?.toString() ?? 'Event Photo',
      description: map['description']?.toString() ?? '',
      categoryName: map['category_name']?.toString() ?? 'Other Celebrations',
      aiOccasion: map['ai_occasion']?.toString() ?? 'General',
      aiConfidence: (map['ai_confidence'] as num?)?.toDouble() ?? 0.0,
      tags: decodedTags,
      faceCount: map['face_count'] as int? ?? 0,
      mediaType: map['media_type']?.toString() ?? 'photo',
      durationMs: map['duration_ms'] as int? ?? 0,
      createdAt: DateTime.tryParse(map['created_at']?.toString() ?? '') ??
          DateTime.now(),
    );
  }
}

class AdminActivityModel {
  final int id;
  final String action;
  final String details;
  final DateTime createdAt;

  const AdminActivityModel({
    required this.id,
    required this.action,
    required this.details,
    required this.createdAt,
  });

  factory AdminActivityModel.fromDbMap(Map<String, dynamic> map) {
    return AdminActivityModel(
      id: map['id'] as int? ?? 0,
      action: map['action'].toString(),
      details: map['details']?.toString() ?? '',
      createdAt: DateTime.tryParse(map['created_at']?.toString() ?? '') ??
          DateTime.now(),
    );
  }
}
