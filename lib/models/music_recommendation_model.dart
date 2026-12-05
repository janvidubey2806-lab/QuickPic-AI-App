class MusicTrackModel {
  final String id;
  final String title;
  final String artist;
  final String language;
  final String mood;
  final int durationSeconds;
  final String assetPath;
  final List<String> occasions;
  final String description;

  const MusicTrackModel({
    required this.id,
    required this.title,
    this.artist = 'QuickPic Studio',
    this.language = 'Instrumental',
    required this.mood,
    required this.durationSeconds,
    required this.assetPath,
    required this.occasions,
    required this.description,
  });

  MusicTrackModel copyWith({
    String? title,
    String? artist,
    String? language,
    String? mood,
    List<String>? occasions,
    String? description,
  }) {
    return MusicTrackModel(
      id: id,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      language: language ?? this.language,
      mood: mood ?? this.mood,
      durationSeconds: durationSeconds,
      assetPath: assetPath,
      occasions: occasions ?? this.occasions,
      description: description ?? this.description,
    );
  }

  Map<String, dynamic> toDbMap() {
    return {
      'id': id,
      'title': title,
      'artist': artist,
      'language': language,
      'mood': mood,
      'duration_seconds': durationSeconds,
      'asset_path': assetPath,
      'occasions_csv': occasions.join(','),
      'description': description,
    };
  }

  factory MusicTrackModel.fromDbMap(Map<String, dynamic> map) {
    final csv = map['occasions_csv']?.toString() ?? 'General';
    return MusicTrackModel(
      id: map['id'].toString(),
      title: map['title'].toString(),
      artist: map['artist']?.toString() ?? 'QuickPic Studio',
      language: map['language']?.toString() ?? 'Instrumental',
      mood: map['mood']?.toString() ?? 'Uplifting',
      durationSeconds: map['duration_seconds'] as int? ?? 12,
      assetPath: map['asset_path'].toString(),
      occasions: csv
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList(),
      description: map['description']?.toString() ?? '',
    );
  }

  String get formattedDuration {
    final mins = durationSeconds ~/ 60;
    final secs = durationSeconds % 60;
    return '$mins:${secs.toString().padLeft(2, '0')}';
  }
}
