import 'dart:convert';

class VideoProjectModel {
  final String id;
  final String title;
  final String caption;
  final String dateText;
  final String template;
  final String transition;
  final double durationSec;
  final String? musicTrackId;
  final List<String> photoPaths;
  final String outputVideoPath;
  final bool exportedToGallery;
  final DateTime createdAt;

  const VideoProjectModel({
    required this.id,
    required this.title,
    required this.caption,
    required this.dateText,
    required this.template,
    required this.transition,
    required this.durationSec,
    this.musicTrackId,
    required this.photoPaths,
    required this.outputVideoPath,
    this.exportedToGallery = false,
    required this.createdAt,
  });

  Map<String, dynamic> toDbMap() {
    return {
      'id': id,
      'title': title,
      'caption': caption,
      'date_text': dateText,
      'template': template,
      'transition': transition,
      'duration_sec': durationSec,
      'music_track_id': musicTrackId,
      'photo_paths_json': jsonEncode(photoPaths),
      'output_video_path': outputVideoPath,
      'exported_to_gallery': exportedToGallery ? 1 : 0,
      'created_at': createdAt.toIso8601String(),
    };
  }

  factory VideoProjectModel.fromDbMap(Map<String, dynamic> map) {
    List<String> paths = [];
    final rawPaths = map['photo_paths_json']?.toString();
    if (rawPaths != null && rawPaths.isNotEmpty) {
      try {
        paths = (jsonDecode(rawPaths) as List)
            .map((e) => e.toString())
            .toList();
      } catch (_) {}
    }

    return VideoProjectModel(
      id: map['id'].toString(),
      title: map['title']?.toString() ?? 'QuickPic Memory',
      caption: map['caption']?.toString() ?? '',
      dateText: map['date_text']?.toString() ?? '',
      template: map['template']?.toString() ?? 'slideshow',
      transition: map['transition']?.toString() ?? 'fade',
      durationSec: (map['duration_sec'] as num?)?.toDouble() ?? 2.8,
      musicTrackId: map['music_track_id']?.toString(),
      photoPaths: paths,
      outputVideoPath: map['output_video_path']?.toString() ?? '',
      exportedToGallery: (map['exported_to_gallery'] as int? ?? 0) == 1,
      createdAt: DateTime.tryParse(map['created_at']?.toString() ?? '') ??
          DateTime.now(),
    );
  }
}
