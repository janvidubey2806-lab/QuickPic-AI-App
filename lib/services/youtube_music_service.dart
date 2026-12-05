import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import '../config/env_config.dart';

class YouTubeSongResult {
  final String videoId;
  final String title;
  final String channelTitle;
  final String thumbnailUrl;
  final String durationLabel;
  final String watchUrl;

  const YouTubeSongResult({
    required this.videoId,
    required this.title,
    required this.channelTitle,
    required this.thumbnailUrl,
    required this.durationLabel,
    required this.watchUrl,
  });
}

/// Searches songs using YouTube Data API v3 (`search` + `videos` endpoints).
class YouTubeMusicService {
  static const _channel = MethodChannel('com.quickpic.smartphoto/video_encoder');
  final String apiKey;

  YouTubeMusicService({String? apiKey})
      : apiKey = apiKey ?? EnvConfig.youtubeApiKey;

  static String suggestQueryForOccasion(String? templateOrOccasion) {
    switch ((templateOrOccasion ?? '').toLowerCase()) {
      case 'birthday':
        return 'happy birthday celebration song';
      case 'anniversary':
        return 'romantic anniversary love song';
      case 'wedding':
        return 'romantic wedding instrumental song';
      case 'travel':
        return 'upbeat travel road trip song';
      case 'family':
        return 'warm family memories song';
      default:
        return 'feel good memories song';
    }
  }

  Future<List<YouTubeSongResult>> searchSongs(
    String query, {
    int maxResults = 10,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      throw Exception('Please enter a song name or mood to search.');
    }
    if (apiKey.isEmpty) {
      throw Exception('YouTube API key is not configured.');
    }

    final searchUri = Uri.https(
      'www.googleapis.com',
      '/youtube/v3/search',
      {
        'part': 'snippet',
        'type': 'video',
        'videoCategoryId': '10', // Music
        'maxResults': '$maxResults',
        'q': trimmed,
        'key': apiKey,
      },
    );

    final searchJson = await _getJson(searchUri);
    final items = (searchJson['items'] as List<dynamic>? ?? const []);
    if (items.isEmpty) return const [];

    final videoIds = <String>[];
    final partial = <Map<String, String>>[];

    for (final raw in items) {
      if (raw is! Map<String, dynamic>) continue;
      final idMap = raw['id'] as Map<String, dynamic>?;
      final snippet = raw['snippet'] as Map<String, dynamic>?;
      final videoId = idMap?['videoId']?.toString() ?? '';
      if (videoId.isEmpty || snippet == null) continue;

      final thumbs = snippet['thumbnails'] as Map<String, dynamic>?;
      final medium = thumbs?['medium'] as Map<String, dynamic>?;
      final defThumb = thumbs?['default'] as Map<String, dynamic>?;
      final thumbUrl =
          (medium?['url'] ?? defThumb?['url'] ?? '').toString();

      videoIds.add(videoId);
      partial.add({
        'videoId': videoId,
        'title': _decodeHtml(snippet['title']?.toString() ?? 'Untitled Song'),
        'channelTitle':
            _decodeHtml(snippet['channelTitle']?.toString() ?? 'YouTube'),
        'thumbnailUrl': thumbUrl,
      });
    }

    final durationsById = await _fetchDurations(videoIds);

    return partial.map((item) {
      final vid = item['videoId']!;
      return YouTubeSongResult(
        videoId: vid,
        title: item['title']!,
        channelTitle: item['channelTitle']!,
        thumbnailUrl: item['thumbnailUrl']!,
        durationLabel: durationsById[vid] ?? '',
        watchUrl: 'https://www.youtube.com/watch?v=$vid',
      );
    }).toList(growable: false);
  }

  Future<Map<String, String>> _fetchDurations(List<String> videoIds) async {
    if (videoIds.isEmpty) return const {};
    try {
      final videosUri = Uri.https(
        'www.googleapis.com',
        '/youtube/v3/videos',
        {
          'part': 'contentDetails',
          'id': videoIds.join(','),
          'key': apiKey,
        },
      );
      final json = await _getJson(videosUri);
      final items = (json['items'] as List<dynamic>? ?? const []);
      final out = <String, String>{};
      for (final raw in items) {
        if (raw is! Map<String, dynamic>) continue;
        final vid = raw['id']?.toString() ?? '';
        final details = raw['contentDetails'] as Map<String, dynamic>?;
        final iso = details?['duration']?.toString() ?? '';
        if (vid.isNotEmpty && iso.isNotEmpty) {
          out[vid] = _formatIsoDuration(iso);
        }
      }
      return out;
    } catch (_) {
      return const {};
    }
  }

  Future<Map<String, dynamic>> _getJson(Uri uri) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12);
    try {
      final req = await client.getUrl(uri);
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final resp = await req.close().timeout(const Duration(seconds: 15));
      final body = await resp.transform(utf8.decoder).join();
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) {
        throw Exception('Unexpected response from YouTube API.');
      }
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        final err = decoded['error'];
        final msg = (err is Map && err['message'] != null)
            ? err['message'].toString()
            : 'YouTube API error (${resp.statusCode})';
        throw Exception(msg);
      }
      return decoded;
    } on SocketException {
      throw Exception('No internet connection. Connect to search YouTube songs.');
    } finally {
      client.close(force: true);
    }
  }

  Future<void> openInYouTube(YouTubeSongResult song) async {
    await _channel.invokeMethod('openExternalUrl', {'url': song.watchUrl});
  }

  static String _formatIsoDuration(String iso) {
    final match = RegExp(r'^PT(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?$').firstMatch(iso);
    if (match == null) return '';
    final h = int.tryParse(match.group(1) ?? '') ?? 0;
    final m = int.tryParse(match.group(2) ?? '') ?? 0;
    final s = int.tryParse(match.group(3) ?? '') ?? 0;
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  static String _decodeHtml(String input) {
    return input
        .replaceAll('&amp;', '&')
        .replaceAll('&#39;', "'")
        .replaceAll('&quot;', '"')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>');
  }
}
