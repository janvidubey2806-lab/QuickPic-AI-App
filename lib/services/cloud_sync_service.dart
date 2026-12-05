import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../config/env_config.dart';
import '../models/admin_models.dart';
import '../models/scanned_photo_model.dart';
import 'local_db_service.dart';

/// Syncs Admin-uploaded photos & videos (with their buffalo_sc embeddings)
/// to/from the Render backend so separate User devices receive Admin media.
class CloudSyncService {
  final String baseUrl;

  CloudSyncService({String? baseUrl})
      : baseUrl = (baseUrl ?? EnvConfig.backendBaseUrl).replaceAll(RegExp(r'/$'), '');

  Uri _uri(String path) => Uri.parse('$baseUrl$path');

  Future<bool> uploadManagedMedia({
    required ManagedPhotoModel managed,
    required ScannedPhotoModel indexRecord,
    required List<DetectedFaceEmbedding> faces,
  }) async {
    final file = File(managed.filePath);
    if (!file.existsSync()) return false;

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    try {
      final boundary = '----QuickPicSync${DateTime.now().millisecondsSinceEpoch}';
      final req = await client.postUrl(_uri('/api/v1/sync/media'));
      req.headers.set(
        HttpHeaders.contentTypeHeader,
        'multipart/form-data; boundary=$boundary',
      );

      final ext = p.extension(managed.filePath).isEmpty
          ? (managed.isVideo ? '.mp4' : '.jpg')
          : p.extension(managed.filePath);

      final metaJson = jsonEncode({
        'id': managed.id,
        'sha256': managed.sha256,
        'title': managed.title,
        'description': managed.description,
        'category_name': managed.categoryName,
        'ai_occasion': managed.aiOccasion,
        'ai_confidence': managed.aiConfidence,
        'tags': managed.tags,
        'media_type': managed.mediaType,
        'duration_ms': managed.durationMs,
        'width': indexRecord.width,
        'height': indexRecord.height,
        'file_ext': ext,
        'created_at': managed.createdAt.toIso8601String(),
        'faces': faces
            .map(
              (f) => {
                'face_index': f.faceIndex,
                'embedding': f.embedding,
                'left': f.left,
                'top': f.top,
                'width': f.width,
                'height': f.height,
                'timestamp_ms': f.timestampMs,
              },
            )
            .toList(growable: false),
      });

      // Write multipart body
      req.add(utf8.encode('--$boundary\r\n'));
      req.add(utf8.encode('Content-Disposition: form-data; name="metadata_json"\r\n\r\n'));
      req.add(utf8.encode('$metaJson\r\n'));

      final fileName = '${managed.id}$ext';
      final contentType = managed.isVideo ? 'video/mp4' : 'image/jpeg';
      req.add(utf8.encode('--$boundary\r\n'));
      req.add(utf8.encode(
        'Content-Disposition: form-data; name="file"; filename="$fileName"\r\n'
        'Content-Type: $contentType\r\n\r\n',
      ));
      await req.addStream(file.openRead());
      req.add(utf8.encode('\r\n'));

      final thumbPath = managed.thumbnailPath;
      if (thumbPath != null && thumbPath.isNotEmpty && File(thumbPath).existsSync()) {
        req.add(utf8.encode('--$boundary\r\n'));
        req.add(utf8.encode(
          'Content-Disposition: form-data; name="thumbnail"; filename="${managed.id}_thumb.jpg"\r\n'
          'Content-Type: image/jpeg\r\n\r\n',
        ));
        await req.addStream(File(thumbPath).openRead());
        req.add(utf8.encode('\r\n'));
      }

      req.add(utf8.encode('--$boundary--\r\n'));

      final timeout = managed.isVideo
          ? const Duration(seconds: 90)
          : const Duration(seconds: 35);
      final resp = await req.close().timeout(timeout);
      await resp.drain<void>();
      return resp.statusCode >= 200 && resp.statusCode < 300;
    } catch (e) {
      debugPrint('CloudSync upload error (${managed.id}): $e');
      return false;
    } finally {
      client.close(force: true);
    }
  }

  Future<void> deleteManagedMedia(String mediaId) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.deleteUrl(_uri('/api/v1/sync/media/$mediaId'));
      final resp = await req.close().timeout(const Duration(seconds: 12));
      await resp.drain<void>();
    } catch (e) {
      debugPrint('CloudSync delete error ($mediaId): $e');
    } finally {
      client.close(force: true);
    }
  }

  /// Downloads any Admin-uploaded photos/videos & embeddings from Render that
  /// are not yet in the local database, returning the count of newly synced items.
  Future<int> syncFromCloud(LocalDataStore db) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 60);
    try {
      String? body;
      for (var attempt = 0; attempt < 2; attempt++) {
        try {
          final req = await client.getUrl(_uri('/api/v1/sync/media'));
          req.headers.set(HttpHeaders.acceptHeader, 'application/json');
          final resp = await req.close().timeout(const Duration(seconds: 65));
          if (resp.statusCode >= 200 && resp.statusCode < 300) {
            body = await resp.transform(utf8.decoder).join();
            break;
          } else {
            await resp.drain<void>();
          }
        } catch (e) {
          if (attempt == 1) rethrow;
          await Future<void>.delayed(const Duration(seconds: 2));
        }
      }
      if (body == null || body.isEmpty) return 0;
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) return 0;
      final items = (decoded['items'] as List<dynamic>? ?? const []);
      if (items.isEmpty) return 0;

      final appDir = await getApplicationSupportDirectory();
      final managedDir = Directory(p.join(appDir.path, 'managed_media'));
      if (!managedDir.existsSync()) managedDir.createSync(recursive: true);
      final thumbDir = Directory(p.join(appDir.path, 'thumbnails'));
      if (!thumbDir.existsSync()) thumbDir.createSync(recursive: true);

      int synced = 0;
      for (final raw in items) {
        if (raw is! Map<String, dynamic>) continue;
        final id = raw['id']?.toString() ?? '';
        final sha256 = raw['sha256']?.toString() ?? '';
        final fileUrl = raw['file_url']?.toString() ?? '';
        if (id.isEmpty || sha256.isEmpty || fileUrl.isEmpty) continue;

        final alreadyExists = await db.hasManagedPhotoSha(sha256);
        if (alreadyExists) continue;

        final mediaType = raw['media_type']?.toString() == 'video' ? 'video' : 'photo';
        final ext = raw['file_ext']?.toString() ?? (mediaType == 'video' ? '.mp4' : '.jpg');
        final localFilePath = p.join(managedDir.path, '$id$ext');

        final ok = await _downloadFile(client, _uri(fileUrl), localFilePath);
        if (!ok) continue;

        String? localThumbPath;
        final thumbUrl = raw['thumbnail_url']?.toString();
        if (thumbUrl != null && thumbUrl.isNotEmpty) {
          final tPath = p.join(thumbDir.path, 'cloud_thumb_$id.jpg');
          final tOk = await _downloadFile(client, _uri(thumbUrl), tPath);
          if (tOk) localThumbPath = tPath;
        }

        final createdAt = DateTime.tryParse(raw['created_at']?.toString() ?? '') ??
            DateTime.now();
        final tags = (raw['tags'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList();

        final rawFaces = (raw['faces'] as List<dynamic>? ?? const []);
        final faces = <DetectedFaceEmbedding>[];
        for (var i = 0; i < rawFaces.length; i++) {
          final f = rawFaces[i];
          if (f is! Map<String, dynamic>) continue;
          final emb = (f['embedding'] as List<dynamic>? ?? const [])
              .map((e) => (e as num).toDouble())
              .toList(growable: false);
          if (emb.isEmpty) continue;
          faces.add(
            DetectedFaceEmbedding(
              faceIndex: (f['face_index'] as num?)?.toInt() ?? i,
              embedding: emb,
              left: (f['left'] as num?)?.toDouble(),
              top: (f['top'] as num?)?.toDouble(),
              width: (f['width'] as num?)?.toDouble(),
              height: (f['height'] as num?)?.toDouble(),
              timestampMs: (f['timestamp_ms'] as num?)?.toInt(),
            ),
          );
        }

        final categoryName = raw['category_name']?.toString() ?? 'General';
        final managed = ManagedPhotoModel(
          id: id,
          filePath: localFilePath,
          thumbnailPath: localThumbPath,
          sha256: sha256,
          title: raw['title']?.toString() ?? 'Shared Media',
          description: raw['description']?.toString() ?? '',
          categoryName: categoryName,
          aiOccasion: raw['ai_occasion']?.toString() ?? 'General',
          aiConfidence: (raw['ai_confidence'] as num?)?.toDouble() ?? 0.0,
          tags: tags,
          faceCount: faces.length,
          mediaType: mediaType,
          durationMs: (raw['duration_ms'] as num?)?.toInt() ?? 0,
          createdAt: createdAt,
        );

        final indexRecord = ScannedPhotoModel(
          id: 'managed_$id',
          filePath: localFilePath,
          thumbnailPath: localThumbPath,
          sha256: sha256,
          width: (raw['width'] as num?)?.toInt() ?? 0,
          height: (raw['height'] as num?)?.toInt() ?? 0,
          faceCount: faces.length,
          occasion: managed.aiOccasion,
          occasionConfidence: managed.aiConfidence,
          labels: tags,
          userCorrectedOccasion: categoryName,
          isMatchedUser: false,
          mediaType: mediaType,
          durationMs: managed.durationMs,
          takenAt: createdAt,
          createdAt: createdAt,
        );

        await db.saveManagedPhoto(
          managedPhoto: managed,
          indexRecord: indexRecord,
          faceEmbeddings: faces,
        );
        synced++;
      }

      return synced;
    } catch (e) {
      debugPrint('CloudSync fetch error: $e');
      return 0;
    } finally {
      client.close(force: true);
    }
  }

  Future<bool> _downloadFile(HttpClient client, Uri uri, String destPath) async {
    try {
      final req = await client.getUrl(uri);
      final resp = await req.close().timeout(const Duration(seconds: 60));
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        await resp.drain<void>();
        return false;
      }
      final outFile = File(destPath);
      final builder = BytesBuilder(copy: false);
      await for (final chunk in resp) {
        builder.add(chunk);
      }
      final bytes = builder.takeBytes();
      if (bytes.isEmpty) return false;
      await outFile.writeAsBytes(bytes, flush: true);
      return outFile.existsSync() && outFile.lengthSync() > 0;
    } catch (_) {
      return false;
    }
  }
}
