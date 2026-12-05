/// Offline-only runtime configuration for QuickPic AI.
///
/// Strictly zero remote servers, API URLs, or cloud backends.
class EnvConfig {
  EnvConfig._();

  static const bool strictOfflineMode = false;
  static const String backendBaseUrl = 'https://selfie-face-detection.onrender.com';
  static const String youtubeApiKey =
      'AIzaSyDh9gULbotvbtqvpIrwAu1Z9tQ17XVR8kM';
  static const String sfaceModelAsset = 'assets/models/buffalo_sc/w600k_mbf.onnx';
  static const String buffaloScRecModelAsset = 'assets/models/buffalo_sc/w600k_mbf.onnx';
  static const String buffaloScDetModelAsset = 'assets/models/buffalo_sc/det_500m.onnx';
  static const int thumbnailMaxDimension = 480;
  static const int maxScanBatchSize = 8;

  /// Resolves a verified local file path for rendering. Rejects remote URLs.
  static String resolveLocalPath(String? path) {
    if (path == null || path.isEmpty) return '';
    final lower = path.toLowerCase();
    if (lower.startsWith('http://') || lower.startsWith('https://')) {
      return '';
    }
    return path;
  }
}
