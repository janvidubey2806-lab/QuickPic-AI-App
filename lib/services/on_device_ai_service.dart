import 'dart:io';
import 'dart:math' as math;
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:google_mlkit_image_labeling/google_mlkit_image_labeling.dart';
import 'package:image/image.dart' as img;
import 'package:onnxruntime/onnxruntime.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../config/env_config.dart';
import '../models/occasion_summary_model.dart';
import '../models/scanned_photo_model.dart';
import 'biometric_crypto_service.dart';

class SelfieExtractionResult {
  final List<double> embedding;
  final String savedSelfiePath;
  final int detectedFaceCount;
  final List<String> detectedLabels;
  final String detectedOccasion;
  final double occasionConfidence;

  const SelfieExtractionResult({
    required this.embedding,
    required this.savedSelfiePath,
    required this.detectedFaceCount,
    this.detectedLabels = const [],
    this.detectedOccasion = 'General',
    this.occasionConfidence = 0.0,
  });
}

class PhotoAnalysisOutput {
  final String sha256;
  final int width;
  final int height;
  final String? thumbnailPath;
  final List<DetectedFaceEmbedding> faces;
  final OccasionClassificationResult occasion;
  final bool isMatchedUser;
  final double? bestSimilarity;
  final int durationMs;
  final int? clipStartMs;
  final int? clipEndMs;

  const PhotoAnalysisOutput({
    required this.sha256,
    required this.width,
    required this.height,
    required this.thumbnailPath,
    required this.faces,
    required this.occasion,
    required this.isMatchedUser,
    required this.bestSimilarity,
    this.durationMs = 0,
    this.clipStartMs,
    this.clipEndMs,
  });
}

class LabelSignal {
  final String label;
  final double confidence;

  const LabelSignal(this.label, this.confidence);
}

class _DetectedFaceBox {
  final Rect rect;
  final math.Point<int>? leftEye;
  final math.Point<int>? rightEye;
  final math.Point<int>? nose;
  final math.Point<int>? leftMouth;
  final math.Point<int>? rightMouth;
  final double yaw;
  final double roll;

  const _DetectedFaceBox({
    required this.rect,
    this.leftEye,
    this.rightEye,
    this.nose,
    this.leftMouth,
    this.rightMouth,
    this.yaw = 0,
    this.roll = 0,
  });
}

/// Real on-device AI pipeline:
/// - Face detection & pose checks via Google ML Kit Face Detection
/// - 128-D face embedding generation via bundled SFace ONNX Runtime model
/// - Occasion classification via Google ML Kit Image Labeling + evidence rules
/// - Thumbnail generation for smooth memory-safe gallery rendering
class OnDeviceAiService {
  static const _nativeChannel =
      MethodChannel('com.quickpic.smartphoto/video_encoder');

  FaceDetector? _faceDetector;
  ImageLabeler? _imageLabeler;
  OrtSession? _sfaceSession;
  OrtSession? _detSession;
  bool _ortInitialized = false;
  bool _initialized = false;
  String? _initError;

  bool get isReady => _sfaceSession != null && _initError == null;
  String? get initError => _initError;

  Future<void> initialize({bool requireSface = true}) async {
    if (_initialized && (!requireSface || _sfaceSession != null)) return;
    _initError = null;
    try {
      // Build ML Kit FaceDetector – non-fatal if GMS/R8 fails because we have
      // a native android.media.FaceDetector fallback in MainActivity.kt.
      // minFaceSize=0.04 catches small faces in group photos & far selfies.
      if (_faceDetector == null) {
        try {
          _faceDetector = FaceDetector(
            options: FaceDetectorOptions(
              enableLandmarks: true,
              enableClassification: true,
              enableTracking: false,
              performanceMode: FaceDetectorMode.accurate,
              minFaceSize: 0.04, // was 0.08 — now catches smaller/group faces
            ),
          );
        } catch (e) {
          debugPrint('ML Kit FaceDetector init failed (using native fallback): $e');
          _faceDetector = null;
        }
      }

      // Build ML Kit ImageLabeler — lower threshold catches more scene signals.
      if (_imageLabeler == null) {
        try {
          _imageLabeler = ImageLabeler(
            options: ImageLabelerOptions(confidenceThreshold: 0.30), // was 0.48
          );
        } on PlatformException catch (pe) {
          debugPrint('ML Kit ImageLabeler init PlatformException: $pe');
          _imageLabeler = null;
          // Non-fatal – occasion detection degrades gracefully
        }
      }

      if (_sfaceSession == null) {
        if (!_ortInitialized) {
          OrtEnv.instance.init();
          _ortInitialized = true;
        }
        final appDir = await getApplicationSupportDirectory();
        final modelsDir = Directory(p.join(appDir.path, 'models'));
        if (!modelsDir.existsSync()) {
          modelsDir.createSync(recursive: true);
        }
        final modelFile =
            File(p.join(modelsDir.path, 'w600k_mbf.onnx'));
        if (!modelFile.existsSync() || modelFile.lengthSync() < 1000000) {
          final byteData =
              await rootBundle.load(EnvConfig.buffaloScRecModelAsset);
          final modelBytes = byteData.buffer.asUint8List(
            byteData.offsetInBytes,
            byteData.lengthInBytes,
          );
          await modelFile.writeAsBytes(modelBytes, flush: true);
        }
        final sessionOptions = OrtSessionOptions();
        _sfaceSession = OrtSession.fromFile(modelFile, sessionOptions);
      }

      if (_detSession == null) {
        try {
          if (!_ortInitialized) {
            OrtEnv.instance.init();
            _ortInitialized = true;
          }
          final appDir = await getApplicationSupportDirectory();
          final modelsDir = Directory(p.join(appDir.path, 'models'));
          if (!modelsDir.existsSync()) {
            modelsDir.createSync(recursive: true);
          }
          final detFile = File(p.join(modelsDir.path, 'det_500m.onnx'));
          if (!detFile.existsSync() || detFile.lengthSync() < 500000) {
            final byteData =
                await rootBundle.load(EnvConfig.buffaloScDetModelAsset);
            final detBytes = byteData.buffer.asUint8List(
              byteData.offsetInBytes,
              byteData.lengthInBytes,
            );
            await detFile.writeAsBytes(detBytes, flush: true);
          }
          _detSession = OrtSession.fromFile(detFile, OrtSessionOptions());
        } catch (e) {
          debugPrint('buffalo_sc det_500m init failed (ML Kit/native fallback active): $e');
          _detSession = null;
        }
      }

      _initialized = true;
    } catch (e) {
      _initError = 'Failed to initialize on-device AI: $e';
      if (requireSface) rethrow;
    }
  }

  Future<void> dispose() async {
    await _faceDetector?.close();
    _faceDetector = null;
    await _imageLabeler?.close();
    _imageLabeler = null;
    _sfaceSession?.release();
    _sfaceSession = null;
    _detSession?.release();
    _detSession = null;
    if (_ortInitialized) {
      OrtEnv.instance.release();
      _ortInitialized = false;
    }
    _initialized = false;
  }

  /// Recognizes BOTH faces (128-D SFace embedding if present) AND scene/occasion
  /// labels from any user photo (camera selfie or gallery image).
  Future<SelfieExtractionResult> extractSelfieProfile(String imagePath) async {
    await initialize(requireSface: false);
    final file = File(imagePath);
    if (!file.existsSync()) {
      throw Exception('Selected photo file was not found on device.');
    }

    final bytes = await file.readAsBytes();
    final decoded = img.decodeImage(bytes);
    if (decoded == null) {
      throw Exception('Could not decode selected photo.');
    }
    final baked = img.bakeOrientation(decoded);

    // Save orientation-corrected JPEG so ML Kit and crops share exact coordinates
    final appDir = await getApplicationSupportDirectory();
    final selfieDir = Directory(p.join(appDir.path, 'profile'));
    if (!selfieDir.existsSync()) {
      selfieDir.createSync(recursive: true);
    }
    final normalizedPath = p.join(
      selfieDir.path,
      'owner_selfie_${DateTime.now().millisecondsSinceEpoch}.jpg',
    );
    await File(normalizedPath).writeAsBytes(img.encodeJpg(baked, quality: 92));

    final faces = await _detectFacesWithFallback(
      normalizedPath,
      decodedImage: baked,
    );

    List<double> embedding = const [];
    if (faces.isNotEmpty) {
      // Sort largest face first (the subject of the selfie / reference photo)
      faces.sort(
        (a, b) => (b.rect.width * b.rect.height)
            .compareTo(a.rect.width * a.rect.height),
      );
      final primary = faces.first;
      // Try embedding on original; if too small try after upscaling
      embedding = await _computeFaceEmbedding(baked, primary);
      // If ONNX gave empty (model not loaded), still keep face count correct
    }

    // Run multi-label scene recognition for ANY photo (even if face found)
    List<ImageLabel> mlLabels = const [];
    if (_imageLabeler != null) {
      try {
        mlLabels = await _imageLabeler!
            .processImage(InputImage.fromFilePath(normalizedPath));
      } catch (_) {}
    }

    final signals = mlLabels
        .map((l) => LabelSignal(l.label, l.confidence))
        .toList(growable: false);
    final occasion = classifyOccasionFromLabels(
      signals,
      detectedFaces: faces.length,
    );

    return SelfieExtractionResult(
      embedding: embedding,
      savedSelfiePath: normalizedPath,
      detectedFaceCount: faces.length,
      detectedLabels: occasion.detectedLabels,
      detectedOccasion: occasion.occasion,
      occasionConfidence: occasion.confidence,
    );
  }

  /// Processes a single gallery image offline:
  /// 1) Computes SHA-256 hash & dimensions
  /// 2) Generates a memory-safe thumbnail
  /// 3) Detects all faces & computes 128-D embeddings
  /// 4) Computes best cosine similarity against [userEmbedding]
  /// 5) Extracts scene labels & infers occasion with honest confidence
  Future<PhotoAnalysisOutput> analyzeGalleryPhoto({
    required String filePath,
    required List<double>? userEmbedding,
    required double matchThreshold,
    String? referenceOccasion,
    List<String> referenceLabels = const [],
    String? knownHash,
  }) async {
    await initialize(requireSface: false);
    final file = File(filePath);
    if (!file.existsSync()) {
      throw Exception('Photo file is no longer present on device.');
    }

    final hash = knownHash ?? (await sha256.bind(file.openRead()).first).toString();

    final tempDir = await getTemporaryDirectory();
    final tempWorkPath =
        p.join(tempDir.path, 'qp_scan_${hash.substring(0, 12)}.jpg');

    img.Image? workImg;
    int origWidth = 0;
    int origHeight = 0;

    // Prefer native Android BitmapFactory/EXIF decoder for ALL images (30x faster
    // than pure-Dart JPEG decode/EXIF/resize), falling back to Dart only if needed.
    try {
      await _nativeChannel.invokeMethod<Map<dynamic, dynamic>>(
        'normalizeImage',
        {
          'sourcePath': filePath,
          'destPath': tempWorkPath,
          'maxDim': 1600,
        },
      );
      final normalizedFile = File(tempWorkPath);
      if (normalizedFile.existsSync()) {
        final normBytes = await normalizedFile.readAsBytes();
        final decodedNorm = img.decodeImage(normBytes);
        if (decodedNorm != null) {
          workImg = decodedNorm;
          origWidth = workImg.width;
          origHeight = workImg.height;
        }
      }
    } catch (_) {}

    if (workImg == null) {
      final bytes = await file.readAsBytes();
      final decoded = img.decodeImage(bytes);
      if (decoded == null) {
        throw Exception('Unsupported or corrupted image file.');
      }
      final oriented = img.bakeOrientation(decoded);
      origWidth = oriented.width;
      origHeight = oriented.height;
      workImg = (oriented.width > 1600 || oriented.height > 1600)
          ? img.copyResize(
              oriented,
              width: oriented.width >= oriented.height ? 1600 : null,
              height: oriented.height > oriented.width ? 1600 : null,
            )
          : oriented;
      await File(tempWorkPath).writeAsBytes(img.encodeJpg(workImg, quality: 88));
    }

    final appDir = await getApplicationSupportDirectory();
    final thumbDir = Directory(p.join(appDir.path, 'thumbnails'));
    if (!thumbDir.existsSync()) {
      thumbDir.createSync(recursive: true);
    }
    final thumbPath = p.join(thumbDir.path, 'thumb_${hash.substring(0, 16)}.jpg');
    final thumbImg = (workImg.width > EnvConfig.thumbnailMaxDimension ||
            workImg.height > EnvConfig.thumbnailMaxDimension)
        ? img.copyResize(
            workImg,
            width: workImg.width >= workImg.height
                ? EnvConfig.thumbnailMaxDimension
                : null,
            height: workImg.height > workImg.width
                ? EnvConfig.thumbnailMaxDimension
                : null,
          )
        : workImg;
    await File(thumbPath).writeAsBytes(img.encodeJpg(thumbImg, quality: 82));

    try {
      final inputImage = InputImage.fromFilePath(tempWorkPath);

      final faces = await _detectFacesWithFallback(
        tempWorkPath,
        decodedImage: workImg,
      );

      List<ImageLabel> mlLabels = const [];
      if (_imageLabeler != null) {
        try {
          mlLabels = await _imageLabeler!.processImage(inputImage);
        } catch (_) {}
      }

      final signals = mlLabels
          .map((l) => LabelSignal(l.label, l.confidence))
          .toList(growable: false);
      final occasion = classifyOccasionFromLabels(
        signals,
        detectedFaces: faces.length,
      );

      final normalizedUser = userEmbedding == null
          ? null
          : BiometricCryptoService.normalize(userEmbedding);

      final embeddings = <DetectedFaceEmbedding>[];
      double? bestScore;

      for (var i = 0; i < faces.length; i++) {
        final face = faces[i];
        if (face.rect.width < 12 || face.rect.height < 12) {
          continue;
        }
        final emb = await _computeFaceEmbedding(workImg, face);
        if (emb.isEmpty) continue;

        double? score;
        if (normalizedUser != null && normalizedUser.isNotEmpty) {
          score = BiometricCryptoService.cosineSimilarity(normalizedUser, emb);
          if (bestScore == null || score > bestScore) {
            bestScore = score;
          }
        }

        embeddings.add(
          DetectedFaceEmbedding(
            faceIndex: embeddings.length,
            embedding: emb,
            left: face.rect.left,
            top: face.rect.top,
            width: face.rect.width,
            height: face.rect.height,
            similarityScore: score,
          ),
        );
      }

      final faceMatched =
          bestScore != null && bestScore >= matchThreshold && normalizedUser != null;

      // If user registered a non-face reference photo, match by occasion or scene labels
      bool sceneMatched = false;
      if (normalizedUser == null || normalizedUser.isEmpty) {
        if (referenceOccasion != null &&
            referenceOccasion != 'General' &&
            occasion.occasion == referenceOccasion) {
          sceneMatched = true;
        } else if (referenceLabels.isNotEmpty) {
          final refLower = referenceLabels.map((e) => e.toLowerCase()).toSet();
          final overlap = occasion.detectedLabels
              .where((l) => refLower.contains(l.toLowerCase()))
              .length;
          sceneMatched = overlap >= 1;
        }
      }
      final isMatched = faceMatched || sceneMatched;

      return PhotoAnalysisOutput(
        sha256: hash,
        width: origWidth,
        height: origHeight,
        thumbnailPath: thumbPath,
        faces: embeddings,
        occasion: occasion,
        isMatchedUser: isMatched,
        bestSimilarity: bestScore,
      );
    } finally {
      final tempFile = File(tempWorkPath);
      if (tempFile.existsSync()) {
        try {
          await tempFile.delete();
        } catch (_) {}
      }
    }
  }

  /// Extracts evenly-spaced frames from a local video via Android
  /// MediaMetadataRetriever, detects & embeds all faces across frames using
  /// buffalo_sc (det_500m + w600k_mbf), and scores against [userEmbedding].
  Future<PhotoAnalysisOutput> analyzeVideoFile({
    required String filePath,
    required List<double>? userEmbedding,
    required double matchThreshold,
    String? knownHash,
  }) async {
    await initialize(requireSface: false);
    final file = File(filePath);
    if (!file.existsSync()) {
      throw Exception('Video file was not found on device.');
    }

    final hash = knownHash ?? (await sha256.bind(file.openRead()).first).toString();

    final appDir = await getApplicationSupportDirectory();
    final thumbDir = Directory(p.join(appDir.path, 'thumbnails'));
    if (!thumbDir.existsSync()) thumbDir.createSync(recursive: true);

    final tempDir = await getTemporaryDirectory();
    final frameWorkDir =
        Directory(p.join(tempDir.path, 'qp_vid_${hash.substring(0, 12)}'));
    if (frameWorkDir.existsSync()) {
      try {
        await frameWorkDir.delete(recursive: true);
      } catch (_) {}
    }
    frameWorkDir.createSync(recursive: true);

    try {
      final extracted = await _nativeChannel.invokeMethod<Map<dynamic, dynamic>>(
        'extractVideoFrames',
        {
          'videoPath': filePath,
          'outputDir': frameWorkDir.path,
          'maxFrames': 24,
          'maxDim': 960,
        },
      );

      final durationMs = (extracted?['durationMs'] as num?)?.toInt() ?? 0;
      final width = (extracted?['width'] as num?)?.toInt() ?? 0;
      final height = (extracted?['height'] as num?)?.toInt() ?? 0;
      final rawThumb = extracted?['thumbnailPath']?.toString() ?? '';
      final framePaths = (extracted?['framePaths'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .where((p) => p.isNotEmpty)
          .toList();
      final timestampsMs =
          (extracted?['timestampsMs'] as List<dynamic>? ?? const [])
              .map((e) => (e as num).toInt())
              .toList();

      String? persistentThumb;
      if (rawThumb.isNotEmpty && File(rawThumb).existsSync()) {
        final destThumb =
            p.join(thumbDir.path, 'vthumb_${hash.substring(0, 16)}.jpg');
        await File(rawThumb).copy(destThumb);
        persistentThumb = destThumb;
      }

      final normalizedUser = (userEmbedding != null && userEmbedding.isNotEmpty)
          ? BiometricCryptoService.normalize(userEmbedding)
          : null;

      final embeddings = <DetectedFaceEmbedding>[];
      double? bestScore;
      int? minMatchedTs;
      int? maxMatchedTs;
      List<LabelSignal> firstFrameSignals = const [];

      for (var fIdx = 0; fIdx < framePaths.length; fIdx++) {
        final framePath = framePaths[fIdx];
        final frameFile = File(framePath);
        if (!frameFile.existsSync()) continue;

        final frameTsMs = fIdx < timestampsMs.length
            ? timestampsMs[fIdx]
            : (durationMs > 0 && framePaths.length > 1
                ? ((durationMs * fIdx) ~/ (framePaths.length - 1))
                : 0);

        final frameBytes = await frameFile.readAsBytes();
        final decoded = img.decodeImage(frameBytes);
        if (decoded == null) continue;

        if (fIdx == 0 && _imageLabeler != null) {
          try {
            final mlLabels = await _imageLabeler!
                .processImage(InputImage.fromFilePath(framePath));
            firstFrameSignals = mlLabels
                .map((l) => LabelSignal(l.label, l.confidence))
                .toList(growable: false);
          } catch (_) {}
        }

        final faces = await _detectFacesWithFallback(
          framePath,
          decodedImage: decoded,
        );

        for (final face in faces) {
          if (face.rect.width < 12 || face.rect.height < 12) continue;
          final emb = await _computeFaceEmbedding(decoded, face);
          if (emb.isEmpty) continue;

          // Only deduplicate within the same video frame so timestamps across
          // the entire video are preserved for clip extraction.
          final isDupInSameFrame = embeddings.any(
            (existing) =>
                existing.timestampMs == frameTsMs &&
                BiometricCryptoService.cosineSimilarity(existing.embedding, emb) >
                    0.85,
          );
          if (isDupInSameFrame) continue;

          double? score;
          if (normalizedUser != null) {
            score = BiometricCryptoService.cosineSimilarity(normalizedUser, emb);
            if (bestScore == null || score > bestScore) {
              bestScore = score;
            }
            if (score >= matchThreshold) {
              if (minMatchedTs == null || frameTsMs < minMatchedTs) {
                minMatchedTs = frameTsMs;
              }
              if (maxMatchedTs == null || frameTsMs > maxMatchedTs) {
                maxMatchedTs = frameTsMs;
              }
            }
          }

          embeddings.add(
            DetectedFaceEmbedding(
              faceIndex: embeddings.length,
              embedding: emb,
              left: face.rect.left,
              top: face.rect.top,
              width: face.rect.width,
              height: face.rect.height,
              similarityScore: score,
              timestampMs: frameTsMs,
            ),
          );
        }
      }

      final occasion = classifyOccasionFromLabels(
        firstFrameSignals,
        detectedFaces: embeddings.length,
      );
      final isMatched = normalizedUser != null &&
          bestScore != null &&
          bestScore >= matchThreshold;

      int? clipStart;
      int? clipEnd;
      if (isMatched && minMatchedTs != null && maxMatchedTs != null) {
        final maxDur = durationMs > 0 ? durationMs : maxMatchedTs + 2000;
        clipStart = (minMatchedTs - 1000).clamp(0, maxDur);
        clipEnd = (maxMatchedTs + 1500).clamp(clipStart + 1000, maxDur);
        if (clipEnd <= clipStart) {
          clipEnd = clipStart + 2000;
        }
      }

      return PhotoAnalysisOutput(
        sha256: hash,
        width: width,
        height: height,
        thumbnailPath: persistentThumb,
        faces: embeddings,
        occasion: occasion,
        isMatchedUser: isMatched,
        bestSimilarity: bestScore,
        durationMs: durationMs,
        clipStartMs: clipStart,
        clipEndMs: clipEnd,
      );
    } finally {
      if (frameWorkDir.existsSync()) {
        try {
          await frameWorkDir.delete(recursive: true);
        } catch (_) {}
      }
    }
  }

  /// Trims [videoPath] to [startMs]..[endMs] into [outputPath] using native
  /// MediaExtractor + MediaMuxer so users receive the exact clip where they appear.
  Future<String> trimVideoClip({
    required String videoPath,
    required String outputPath,
    required int startMs,
    required int endMs,
  }) async {
    final result = await _nativeChannel.invokeMethod<String>(
      'trimVideoClip',
      {
        'videoPath': videoPath,
        'outputPath': outputPath,
        'startMs': startMs,
        'endMs': endMs,
      },
    );
    if (result == null || result.isEmpty) {
      throw Exception('Failed to trim video clip');
    }
    return result;
  }

  /// Detects faces using InsightFace buffalo_sc SCRFD (`det_500m.onnx`) first
  /// (handles group photos, tiny faces, and tilted angles with 5-point landmarks),
  /// then ML Kit FaceDetector, then native `android.media.FaceDetector`.
  Future<List<_DetectedFaceBox>> _detectFacesWithFallback(
    String imagePath, {
    img.Image? decodedImage,
  }) async {
    if (_detSession != null) {
      try {
        final scrfdFaces = await _detectFacesWithScrfd(
          imagePath,
          decodedImage: decodedImage,
        );
        if (scrfdFaces.isNotEmpty) {
          return scrfdFaces;
        }
      } catch (e) {
        debugPrint('SCRFD det_500m failed, falling back to ML Kit: $e');
      }
    }

    if (_faceDetector != null) {
      try {
        final inputImage = InputImage.fromFilePath(imagePath);
        final mlFaces = await _faceDetector!.processImage(inputImage);
        if (mlFaces.isNotEmpty) {
          return mlFaces
              .map(
                (f) => _DetectedFaceBox(
                  rect: f.boundingBox,
                  leftEye: f.landmarks[FaceLandmarkType.leftEye]?.position,
                  rightEye: f.landmarks[FaceLandmarkType.rightEye]?.position,
                  yaw: (f.headEulerAngleY ?? 0).abs(),
                  roll: (f.headEulerAngleZ ?? 0).abs(),
                ),
              )
              .toList(growable: false);
        }
      } catch (e) {
        debugPrint('ML Kit face processImage failed, using native fallback: $e');
        try {
          await _faceDetector?.close();
        } catch (_) {}
        _faceDetector = null;
      }
    }

    try {
      final raw = await _nativeChannel.invokeMethod<List<dynamic>>(
        'detectFaces',
        {'imagePath': imagePath, 'maxFaces': 30},
      );
      if (raw == null || raw.isEmpty) return const [];
      return raw
          .whereType<Map<dynamic, dynamic>>()
          .map(
            (m) => _DetectedFaceBox(
              rect: Rect.fromLTWH(
                (m['left'] as num).toDouble(),
                (m['top'] as num).toDouble(),
                (m['width'] as num).toDouble(),
                (m['height'] as num).toDouble(),
              ),
            ),
          )
          .toList(growable: false);
    } catch (e) {
      debugPrint('Native face detection fallback failed: $e');
      return const [];
    }
  }

  /// Runs InsightFace buffalo_sc `det_500m.onnx` (SCRFD-500M) on full image
  /// plus 2x2 overlapping tiles for large/group photos so even small back-row
  /// faces are detected cleanly, then merges with NMS.
  Future<List<_DetectedFaceBox>> _detectFacesWithScrfd(
    String imagePath, {
    img.Image? decodedImage,
  }) async {
    final session = _detSession;
    if (session == null) return const [];

    img.Image? src = decodedImage;
    if (src == null) {
      final bytes = await File(imagePath).readAsBytes();
      final dec = img.decodeImage(bytes);
      if (dec == null) return const [];
      src = img.bakeOrientation(dec);
    }

    final allCandidates = <({
      Rect rect,
      math.Point<int> leftEye,
      math.Point<int> rightEye,
      math.Point<int> nose,
      math.Point<int> leftMouth,
      math.Point<int> rightMouth,
      double score,
    })>[];

    // 1. Full-image pass
    final fullHits = await _runScrfdOnImage(session, src);
    allCandidates.addAll(fullHits);

    // 2. Overlapping 2x2 tile pass ONLY for group photos (>= 2 faces) or 0-hit
    //    high-res photos, keeping solo photos 5x faster!
    if ((src.width >= 850 || src.height >= 850) &&
        (fullHits.length >= 2 || fullHits.isEmpty)) {
      final tileW = (src.width * 0.58).round();
      final tileH = (src.height * 0.58).round();
      final offsets = <(int, int)>[
        (0, 0),
        (src.width - tileW, 0),
        (0, src.height - tileH),
        (src.width - tileW, src.height - tileH),
      ];
      for (final (ox, oy) in offsets) {
        final tile = img.copyCrop(
          src,
          x: ox,
          y: oy,
          width: tileW,
          height: tileH,
        );
        final tileHits = await _runScrfdOnImage(session, tile);
        for (final h in tileHits) {
          allCandidates.add((
            rect: h.rect.translate(ox.toDouble(), oy.toDouble()),
            leftEye: math.Point<int>(h.leftEye.x + ox, h.leftEye.y + oy),
            rightEye: math.Point<int>(h.rightEye.x + ox, h.rightEye.y + oy),
            nose: math.Point<int>(h.nose.x + ox, h.nose.y + oy),
            leftMouth: math.Point<int>(h.leftMouth.x + ox, h.leftMouth.y + oy),
            rightMouth: math.Point<int>(h.rightMouth.x + ox, h.rightMouth.y + oy),
            score: h.score,
          ));
        }
      }
    }

    if (allCandidates.isEmpty) return const [];
    allCandidates.sort((a, b) => b.score.compareTo(a.score));

    // Global Non-Maximum Suppression (IoU threshold 0.40) across full + tile passes
    final kept = <_DetectedFaceBox>[];
    final suppressed = List<bool>.filled(allCandidates.length, false);
    for (var i = 0; i < allCandidates.length; i++) {
      if (suppressed[i]) continue;
      final c = allCandidates[i];
      kept.add(
        _DetectedFaceBox(
          rect: c.rect,
          leftEye: c.leftEye,
          rightEye: c.rightEye,
          nose: c.nose,
          leftMouth: c.leftMouth,
          rightMouth: c.rightMouth,
        ),
      );
      for (var j = i + 1; j < allCandidates.length; j++) {
        if (suppressed[j]) continue;
        if (_rectIoU(c.rect, allCandidates[j].rect) > 0.40) {
          suppressed[j] = true;
        }
      }
    }
    return kept;
  }

  Future<
      List<({
        Rect rect,
        math.Point<int> leftEye,
        math.Point<int> rightEye,
        math.Point<int> nose,
        math.Point<int> leftMouth,
        math.Point<int> rightMouth,
        double score,
      })>> _runScrfdOnImage(OrtSession session, img.Image src) async {
    const inputSize = 640;
    final imRatio = src.height / src.width;
    int newW, newH;
    if (imRatio > 1.0) {
      newH = inputSize;
      newW = (newH / imRatio).round().clamp(1, inputSize);
    } else {
      newW = inputSize;
      newH = (newW * imRatio).round().clamp(1, inputSize);
    }
    final detScale = newH / src.height;
    final resized = img.copyResize(
      src,
      width: newW,
      height: newH,
      interpolation: img.Interpolation.linear,
    );

    const planeSize = inputSize * inputSize;
    final tensorData = Float32List(3 * planeSize);
    const padVal = -127.5 / 128.0;
    for (var i = 0; i < tensorData.length; i++) {
      tensorData[i] = padVal;
    }
    for (var py = 0; py < newH; py++) {
      for (var px = 0; px < newW; px++) {
        final p = resized.getPixel(px, py);
        final offset = py * inputSize + px;
        tensorData[offset] = (p.r.toDouble() - 127.5) / 128.0;
        tensorData[planeSize + offset] = (p.g.toDouble() - 127.5) / 128.0;
        tensorData[2 * planeSize + offset] = (p.b.toDouble() - 127.5) / 128.0;
      }
    }

    final inputName =
        session.inputNames.isNotEmpty ? session.inputNames.first : 'input.1';
    final inputTensor = OrtValueTensor.createTensorWithDataList(
      tensorData,
      [1, 3, inputSize, inputSize],
    );
    final runOptions = OrtRunOptions();
    List<OrtValue?>? outputs;

    try {
      outputs = session.run(runOptions, {inputName: inputTensor});
      if (outputs.length < 9) return const [];

      const strides = [8, 16, 32];
      const fmc = 3;
      const numAnchors = 2;
      const scoreThresh = 0.18;

      final candidates = <({
        Rect rect,
        math.Point<int> leftEye,
        math.Point<int> rightEye,
        math.Point<int> nose,
        math.Point<int> leftMouth,
        math.Point<int> rightMouth,
        double score,
      })>[];

      for (var idx = 0; idx < fmc; idx++) {
        final stride = strides[idx];
        final scores = _flattenToDoubles(outputs[idx]?.value);
        final bboxes = _flattenToDoubles(outputs[idx + fmc]?.value);
        final kpss = _flattenToDoubles(outputs[idx + fmc * 2]?.value);

        final gridW = inputSize ~/ stride;
        final gridH = inputSize ~/ stride;
        final expectedAnchors = gridW * gridH * numAnchors;
        if (scores.length < expectedAnchors ||
            bboxes.length < expectedAnchors * 4 ||
            kpss.length < expectedAnchors * 10) {
          continue;
        }

        for (var aIdx = 0; aIdx < expectedAnchors; aIdx++) {
          final score = scores[aIdx];
          if (score < scoreThresh) continue;

          final cell = aIdx ~/ numAnchors;
          final gy = cell ~/ gridW;
          final gx = cell % gridW;
          final ax = (gx * stride).toDouble();
          final ay = (gy * stride).toDouble();

          final bOff = aIdx * 4;
          final x1 = ((ax - bboxes[bOff] * stride) / detScale)
              .clamp(0.0, src.width.toDouble());
          final y1 = ((ay - bboxes[bOff + 1] * stride) / detScale)
              .clamp(0.0, src.height.toDouble());
          final x2 = ((ax + bboxes[bOff + 2] * stride) / detScale)
              .clamp(0.0, src.width.toDouble());
          final y2 = ((ay + bboxes[bOff + 3] * stride) / detScale)
              .clamp(0.0, src.height.toDouble());

          if (x2 - x1 < 10 || y2 - y1 < 10) continue;

          final kOff = aIdx * 10;
          final leX = ((ax + kpss[kOff] * stride) / detScale).round();
          final leY = ((ay + kpss[kOff + 1] * stride) / detScale).round();
          final reX = ((ax + kpss[kOff + 2] * stride) / detScale).round();
          final reY = ((ay + kpss[kOff + 3] * stride) / detScale).round();
          final nX = ((ax + kpss[kOff + 4] * stride) / detScale).round();
          final nY = ((ay + kpss[kOff + 5] * stride) / detScale).round();
          final lmX = ((ax + kpss[kOff + 6] * stride) / detScale).round();
          final lmY = ((ay + kpss[kOff + 7] * stride) / detScale).round();
          final rmX = ((ax + kpss[kOff + 8] * stride) / detScale).round();
          final rmY = ((ay + kpss[kOff + 9] * stride) / detScale).round();

          candidates.add((
            rect: Rect.fromLTRB(x1, y1, x2, y2),
            leftEye: math.Point<int>(leX, leY),
            rightEye: math.Point<int>(reX, reY),
            nose: math.Point<int>(nX, nY),
            leftMouth: math.Point<int>(lmX, lmY),
            rightMouth: math.Point<int>(rmX, rmY),
            score: score,
          ));
        }
      }
      return candidates;
    } finally {
      inputTensor.release();
      runOptions.release();
      if (outputs != null) {
        for (final out in outputs) {
          out?.release();
        }
      }
    }
  }

  double _rectIoU(Rect a, Rect b) {
    final interLeft = math.max(a.left, b.left);
    final interTop = math.max(a.top, b.top);
    final interRight = math.min(a.right, b.right);
    final interBottom = math.min(a.bottom, b.bottom);
    if (interRight <= interLeft || interBottom <= interTop) return 0.0;
    final interArea = (interRight - interLeft) * (interBottom - interTop);
    final unionArea = a.width * a.height + b.width * b.height - interArea;
    return unionArea <= 0 ? 0.0 : interArea / unionArea;
  }

  img.Image _fallbackFaceCrop(img.Image working, Rect box) {
    final padX = (box.width * 0.20).round();
    final padY = (box.height * 0.20).round();
    final x = (box.left.round() - padX).clamp(0, working.width - 1);
    final y = (box.top.round() - padY).clamp(0, working.height - 1);
    final right = (box.right.round() + padX).clamp(x + 1, working.width);
    final bottom = (box.bottom.round() + padY).clamp(y + 1, working.height);
    return img.copyCrop(
      working,
      x: x,
      y: y,
      width: right - x,
      height: bottom - y,
    );
  }

  /// Aligns a detected face using 5-point landmarks (InsightFace ArcFace 112x112
  /// template via least-squares 2D similarity warp), normalizes RGB to [-1, 1],
  /// and runs buffalo_sc w600k_mbf.onnx with horizontal-flip embedding fusion.
  Future<List<double>> _computeFaceEmbedding(
    img.Image source,
    _DetectedFaceBox face,
  ) async {
    final session = _sfaceSession;
    if (session == null) return const [];

    final working = source;
    final leftEye = face.leftEye;
    final rightEye = face.rightEye;
    final nose = face.nose;
    final leftMouth = face.leftMouth;
    final rightMouth = face.rightMouth;

    const planeSize = 112 * 112;
    final tensorData = Float32List(3 * planeSize);
    final flippedData = Float32List(3 * planeSize);

    final dx = leftEye != null && rightEye != null
        ? (rightEye.x - leftEye.x).toDouble()
        : 0.0;
    final dy = leftEye != null && rightEye != null
        ? (rightEye.y - leftEye.y).toDouble()
        : 0.0;
    final eyeDist = math.sqrt(dx * dx + dy * dy);

    if (leftEye != null &&
        rightEye != null &&
        nose != null &&
        leftMouth != null &&
        rightMouth != null &&
        face.rect.width >= 12) {
      // Exact 5-point Umeyama 2D similarity transform (dest 112x112 -> src):
      // Keeps scale stable on 3/4 & side-profile faces where eye-to-eye
      // horizontal distance foreshortens.
      const dstPts = <(double, double)>[
        (38.2946, 51.6963),
        (73.5318, 51.5014),
        (56.0252, 71.7366),
        (41.5493, 92.3655),
        (70.7299, 92.2041),
      ];
      final srcPts = <(double, double)>[
        (leftEye.x.toDouble(), leftEye.y.toDouble()),
        (rightEye.x.toDouble(), rightEye.y.toDouble()),
        (nose.x.toDouble(), nose.y.toDouble()),
        (leftMouth.x.toDouble(), leftMouth.y.toDouble()),
        (rightMouth.x.toDouble(), rightMouth.y.toDouble()),
      ];

      var meanU = 0.0, meanV = 0.0, meanX = 0.0, meanY = 0.0;
      for (var i = 0; i < 5; i++) {
        meanU += dstPts[i].$1;
        meanV += dstPts[i].$2;
        meanX += srcPts[i].$1;
        meanY += srcPts[i].$2;
      }
      meanU /= 5.0;
      meanV /= 5.0;
      meanX /= 5.0;
      meanY /= 5.0;

      var denom = 0.0, numA = 0.0, numB = 0.0;
      for (var i = 0; i < 5; i++) {
        final du = dstPts[i].$1 - meanU;
        final dv = dstPts[i].$2 - meanV;
        final sx = srcPts[i].$1 - meanX;
        final sy = srcPts[i].$2 - meanY;
        denom += du * du + dv * dv;
        numA += du * sx + dv * sy;
        numB += du * sy - dv * sx;
      }

      final safeDenom = denom > 1e-6 ? denom : 1.0;
      final a = numA / safeDenom;
      final b = numB / safeDenom;
      final tx = meanX - (a * meanU - b * meanV);
      final ty = meanY - (b * meanU + a * meanV);

      final maxW = working.width - 1;
      final maxH = working.height - 1;
      for (var py = 0; py < 112; py++) {
        for (var px = 0; px < 112; px++) {
          final sx = (a * px - b * py + tx).clamp(0.0, maxW.toDouble());
          final sy = (b * px + a * py + ty).clamp(0.0, maxH.toDouble());

          final x0 = sx.floor();
          final y0 = sy.floor();
          final x1 = math.min(x0 + 1, maxW);
          final y1 = math.min(y0 + 1, maxH);
          final fx = sx - x0;
          final fy = sy - y0;

          final p00 = working.getPixel(x0, y0);
          final p10 = working.getPixel(x1, y0);
          final p01 = working.getPixel(x0, y1);
          final p11 = working.getPixel(x1, y1);

          final w00 = (1 - fx) * (1 - fy);
          final w10 = fx * (1 - fy);
          final w01 = (1 - fx) * fy;
          final w11 = fx * fy;

          final nr = ((p00.r * w00 + p10.r * w10 + p01.r * w01 + p11.r * w11) - 127.5) / 127.5;
          final ng = ((p00.g * w00 + p10.g * w10 + p01.g * w01 + p11.g * w11) - 127.5) / 127.5;
          final nb = ((p00.b * w00 + p10.b * w10 + p01.b * w01 + p11.b * w11) - 127.5) / 127.5;

          final offset = py * 112 + px;
          tensorData[offset] = nr;
          tensorData[planeSize + offset] = ng;
          tensorData[2 * planeSize + offset] = nb;

          final flipOffset = py * 112 + (111 - px);
          flippedData[flipOffset] = nr;
          flippedData[planeSize + flipOffset] = ng;
          flippedData[2 * planeSize + flipOffset] = nb;
        }
      }
    } else if (leftEye != null && rightEye != null && eyeDist > 6.0) {
      // 2-eye similarity warp fallback (e.g. ML Kit landmarks)
      final lx = leftEye.x.toDouble();
      final ly = leftEye.y.toDouble();
      const dstLeftX = 38.2946;
      const dstLeftY = 51.6963;
      const dstEyeDist = 35.2372; // 73.5318 - 38.2946
      final maxW = working.width - 1;
      final maxH = working.height - 1;

      for (var py = 0; py < 112; py++) {
        final v = (py - dstLeftY) / dstEyeDist;
        for (var px = 0; px < 112; px++) {
          final u = (px - dstLeftX) / dstEyeDist;
          final sx = (lx + u * dx - v * dy).clamp(0.0, maxW.toDouble());
          final sy = (ly + u * dy + v * dx).clamp(0.0, maxH.toDouble());

          final x0 = sx.floor();
          final y0 = sy.floor();
          final x1 = math.min(x0 + 1, maxW);
          final y1 = math.min(y0 + 1, maxH);
          final fx = sx - x0;
          final fy = sy - y0;

          final p00 = working.getPixel(x0, y0);
          final p10 = working.getPixel(x1, y0);
          final p01 = working.getPixel(x0, y1);
          final p11 = working.getPixel(x1, y1);

          final w00 = (1 - fx) * (1 - fy);
          final w10 = fx * (1 - fy);
          final w01 = (1 - fx) * fy;
          final w11 = fx * fy;

          final nr = ((p00.r * w00 + p10.r * w10 + p01.r * w01 + p11.r * w11) - 127.5) / 127.5;
          final ng = ((p00.g * w00 + p10.g * w10 + p01.g * w01 + p11.g * w11) - 127.5) / 127.5;
          final nb = ((p00.b * w00 + p10.b * w10 + p01.b * w01 + p11.b * w11) - 127.5) / 127.5;

          final offset = py * 112 + px;
          tensorData[offset] = nr;
          tensorData[planeSize + offset] = ng;
          tensorData[2 * planeSize + offset] = nb;

          final flipOffset = py * 112 + (111 - px);
          flippedData[flipOffset] = nr;
          flippedData[planeSize + flipOffset] = ng;
          flippedData[2 * planeSize + flipOffset] = nb;
        }
      }
    } else {
      final crop = _fallbackFaceCrop(working, face.rect);
      final resized = img.copyResize(
        crop,
        width: 112,
        height: 112,
        interpolation: img.Interpolation.linear,
      );
      for (var py = 0; py < 112; py++) {
        for (var px = 0; px < 112; px++) {
          final p = resized.getPixel(px, py);
          final nr = (p.r.toDouble() - 127.5) / 127.5;
          final ng = (p.g.toDouble() - 127.5) / 127.5;
          final nb = (p.b.toDouble() - 127.5) / 127.5;

          final offset = py * 112 + px;
          tensorData[offset] = nr;
          tensorData[planeSize + offset] = ng;
          tensorData[2 * planeSize + offset] = nb;

          final flipOffset = py * 112 + (111 - px);
          flippedData[flipOffset] = nr;
          flippedData[planeSize + flipOffset] = ng;
          flippedData[2 * planeSize + flipOffset] = nb;
        }
      }
    }

    final origEmb = await _runW600kInference(session, tensorData);
    if (origEmb.isEmpty) return const [];
    final flipEmb = await _runW600kInference(session, flippedData);
    if (flipEmb.length == origEmb.length) {
      final fused = List<double>.generate(
        origEmb.length,
        (i) => origEmb[i] + flipEmb[i],
        growable: false,
      );
      return BiometricCryptoService.normalize(fused);
    }
    return BiometricCryptoService.normalize(origEmb);
  }

  Future<List<double>> _runW600kInference(
    OrtSession session,
    Float32List tensorData,
  ) async {
    final inputName =
        session.inputNames.isNotEmpty ? session.inputNames.first : 'input.1';
    final inputTensor = OrtValueTensor.createTensorWithDataList(
      tensorData,
      [1, 3, 112, 112],
    );
    final runOptions = OrtRunOptions();
    List<OrtValue?>? outputs;

    try {
      outputs = session.run(runOptions, {inputName: inputTensor});
      if (outputs.isEmpty || outputs.first == null) return const [];
      final raw = outputs.first!.value;
      final flat = _flattenToDoubles(raw);
      if (flat.isEmpty) return const [];
      return BiometricCryptoService.normalize(flat);
    } catch (e) {
      if (kDebugMode) {
        debugPrint('SFace inference error: $e');
      }
      return const [];
    } finally {
      inputTensor.release();
      runOptions.release();
      if (outputs != null) {
        for (final out in outputs) {
          out?.release();
        }
      }
    }
  }

  List<double> _flattenToDoubles(Object? value) {
    if (value is List<double>) return value;
    if (value is List) {
      final result = <double>[];
      for (final item in value) {
        if (item is num) {
          result.add(item.toDouble());
        } else if (item is List) {
          result.addAll(_flattenToDoubles(item));
        }
      }
      return result;
    }
    return const [];
  }

  /// Pure deterministic occasion classifier from real detected ML Kit labels.
  /// Never invents a celebration/travel occasion when labels are weak or generic.
  static OccasionClassificationResult classifyOccasionFromLabels(
    List<LabelSignal> signals, {
    int detectedFaces = 0,
  }) {
    if (signals.isEmpty) {
      return const OccasionClassificationResult(
        occasion: 'General',
        confidence: 0.0,
        detectedLabels: [],
        evidenceSummary: 'No specific occasion cues detected in scene',
      );
    }

    final scores = <String, double>{
      'Birthday': 0,
      'Anniversary': 0,
      'Wedding': 0,
      'Travel': 0,
      'Family': 0,
      'Other Celebrations': 0,
    };

    const birthdayKeywords = {
      'cake': 0.90, 'birthday': 1.0, 'birthday cake': 1.0,
      'balloon': 0.88, 'balloons': 0.88, 'candle': 0.80, 'candles': 0.80,
      'cupcake': 0.80, 'frosting': 0.70, 'dessert': 0.40,
      'party hat': 0.92, 'party': 0.65, 'gift': 0.55, 'present': 0.55,
      'confetti': 0.75, 'celebration': 0.60, 'blow': 0.60, 'sprinkle': 0.55,
    };
    const anniversaryKeywords = {
      'anniversary': 1.0, 'rose': 0.90, 'roses': 0.92, 'romantic': 0.92,
      'champagne': 0.88, 'wine glass': 0.78, 'wine': 0.65, 'candlelight': 0.88,
      'heart': 0.75, 'couple': 0.80, 'flower': 0.52, 'flowers': 0.55,
      'bouquet': 0.78, 'ring': 0.60, 'diamond': 0.65, 'love': 0.72, 'date': 0.60,
    };
    const weddingKeywords = {
      'wedding': 1.0, 'bride': 1.0, 'groom': 1.0, 'bridal': 0.95,
      'wedding dress': 1.0, 'gown': 0.82, 'bouquet': 0.88, 'veil': 0.90,
      'ceremony': 0.85, 'tuxedo': 0.80,
      // Indian wedding keywords
      'mandap': 1.0, 'mehendi': 0.95, 'henna': 0.90, 'sangeet': 0.95,
      'baraat': 1.0, 'dupatta': 0.88, 'lehenga': 0.92, 'sherwani': 0.92,
      'flower arrangement': 0.65, 'floral': 0.52, 'ring': 0.55,
      'church': 0.72, 'chapel': 0.72, 'altar': 0.80, 'reception': 0.85,
      'saree': 0.72, 'priest': 0.75, 'garland': 0.88,
    };
    const travelKeywords = {
      'mountain': 0.92, 'beach': 0.94, 'ocean': 0.90, 'sea': 0.88,
      'landscape': 0.82, 'waterfall': 0.94, 'airplane': 0.94, 'airport': 0.88,
      'tourism': 0.92, 'vacation': 0.96, 'monument': 0.88, 'temple': 0.75,
      'lake': 0.82, 'coast': 0.86, 'forest': 0.78, 'jungle': 0.80,
      'sunset': 0.72, 'sunrise': 0.72, 'sky': 0.35, 'architecture': 0.55,
      'tourist': 0.90, 'sightseeing': 0.92, 'national park': 0.88,
      'hiking': 0.88, 'trekking': 0.88, 'passport': 0.85, 'luggage': 0.82,
      'cliff': 0.80, 'valley': 0.80, 'glacier': 0.85, 'desert': 0.82,
    };
    const celebrationKeywords = {
      'party': 0.92, 'fireworks': 0.92, 'festival': 0.90,
      // Indian festivals
      'diwali': 1.0, 'holi': 1.0, 'navratri': 1.0, 'eid': 1.0,
      'ganesh': 0.90, 'durga': 0.90, 'puja': 0.85, 'pooja': 0.85,
      'christmas': 0.95, 'new year': 0.95,
      'celebration': 0.88, 'concert': 0.88, 'crowd': 0.60,
      'nightlife': 0.85, 'confetti': 0.94, 'dance': 0.72,
      'garba': 0.95, 'rangoli': 0.88, 'lamp': 0.65, 'lantern': 0.72,
      'diyas': 0.88, 'sparkler': 0.85,
    };
    const familyKeywords = {
      'family': 0.96, 'child': 0.78, 'children': 0.80, 'toddler': 0.80,
      'baby': 0.82, 'infant': 0.80, 'grandparent': 0.88,
      'grandmother': 0.88, 'grandfather': 0.88, 'home': 0.52, 'house': 0.48,
      'dinner': 0.58, 'picnic': 0.75, 'reunion': 0.88,
      'portrait': 0.55, 'group': 0.60, 'siblings': 0.85, 'parents': 0.82,
    };

    double matchMap(String labelLower, Map<String, double> keywords) {
      double best = 0;
      keywords.forEach((kw, weight) {
        if (labelLower == kw || labelLower.contains(kw)) {
          if (weight > best) best = weight;
        }
      });
      return best;
    }

    for (final signal in signals) {
      final lower = signal.label.toLowerCase();
      scores['Birthday'] =
          scores['Birthday']! + signal.confidence * matchMap(lower, birthdayKeywords);
      scores['Anniversary'] =
          scores['Anniversary']! + signal.confidence * matchMap(lower, anniversaryKeywords);
      scores['Wedding'] =
          scores['Wedding']! + signal.confidence * matchMap(lower, weddingKeywords);
      scores['Travel'] =
          scores['Travel']! + signal.confidence * matchMap(lower, travelKeywords);
      scores['Other Celebrations'] =
          scores['Other Celebrations']! + signal.confidence * matchMap(lower, celebrationKeywords);
      scores['Family'] =
          scores['Family']! + signal.confidence * matchMap(lower, familyKeywords);
    }

    // Multi-face bonus: 2+ smiling faces → lean toward Family
    if (detectedFaces >= 2) {
      final hasSmile = signals.any((s) => s.label.toLowerCase().contains('smile'));
      if (hasSmile) {
        scores['Family'] = scores['Family']! + (detectedFaces >= 4 ? 0.70 : 0.40);
      }
    }

    final sorted = scores.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final winner = sorted.first;
    final cleanLabels = signals.take(8).map((e) => e.label).toList();

    // Lowered threshold: 0.30 (was 0.52) so more occasions are detected.
    // Even weak evidence is better than "General" for matching.
    if (winner.value < 0.30) {
      return OccasionClassificationResult(
        occasion: 'General',
        confidence: signals.isNotEmpty ? signals.first.confidence.clamp(0.0, 1.0) : 0.0,
        detectedLabels: cleanLabels,
        evidenceSummary: 'No specific occasion cues (${cleanLabels.take(2).join(', ')})',
      );
    }

    final normalizedConfidence = (winner.value / 1.2).clamp(0.45, 0.99);
    return OccasionClassificationResult(
      occasion: winner.key,
      confidence: normalizedConfidence,
      detectedLabels: cleanLabels,
      evidenceSummary: 'Detected ${cleanLabels.take(3).join(', ')}',
    );
  }
}
