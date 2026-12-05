import 'dart:async';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:photo_manager/photo_manager.dart';
import '../config/env_config.dart';
import '../models/scan_progress_model.dart';
import '../models/scanned_photo_model.dart';
import 'local_db_service.dart';
import 'on_device_ai_service.dart';
import 'storage_service.dart';

/// Resumable, batch-based offline photo scanner combining Android scoped storage
/// access (`photo_manager`) and manual file fallback with real on-device AI.
class PhotoScannerService {
  final LocalDataStore _db;
  final OnDeviceAiService _ai;
  final StorageService? _storage;

  bool _isPaused = false;
  bool _isCancelled = false;
  Completer<void>? _resumeCompleter;

  PhotoScannerService(this._db, this._ai, [this._storage]);

  void pause() {
    _isPaused = true;
    _resumeCompleter ??= Completer<void>();
  }

  void resume() {
    _isPaused = false;
    if (_resumeCompleter != null && !_resumeCompleter!.isCompleted) {
      _resumeCompleter!.complete();
    }
    _resumeCompleter = null;
  }

  void cancel() {
    _isCancelled = true;
    resume();
  }

  void resetFlags() {
    _isPaused = false;
    _isCancelled = false;
    _resumeCompleter = null;
  }

  /// Requests scoped photo permission and returns normalized permission state.
  Future<PermissionState> requestGalleryPermission() {
    return PhotoManager.requestPermissionExtend(
      requestOption: const PermissionRequestOption(
        androidPermission: AndroidPermission(
          type: RequestType.image,
          mediaLocation: false,
        ),
      ),
    );
  }

  Future<void> openAppSettings() => PhotoManager.openSetting();

  /// Scans all accessible gallery images in batches, skipping already-indexed
  /// items so scans are fast and resumable across app restarts.
  Stream<ScanProgressState> scanDeviceGallery({
    int pageSize = 40,
  }) async* {
    resetFlags();
    var state = const ScanProgressState(status: ScanStatus.requestingPermission);
    yield state;

    final perm = await requestGalleryPermission();
    if (!perm.hasAccess) {
      yield state.copyWith(
        status: ScanStatus.permissionDenied,
        errorMessage:
            'Photo library access was denied. You can enable permission in Settings or pick photos manually below.',
      );
      return;
    }

    final profile = await _db.getUserProfile();
    final userEmbedding = await _db.loadFaceProfileEmbedding();
    final threshold = profile?.thresholdMode.threshold ?? 0.36;
    final refOccasion = await _storage?.getRecognizedOccasion();
    final refLabels = await _storage?.getRecognizedLabels() ?? const [];

    int initialMatched = 0;
    if ((userEmbedding != null && userEmbedding.isNotEmpty) ||
        (refOccasion != null && refOccasion != 'General') ||
        refLabels.isNotEmpty) {
      initialMatched = await _db.recalculateMatches(
        userEmbedding: userEmbedding ?? const [],
        threshold: threshold,
        referenceOccasion: refOccasion,
        referenceLabels: refLabels,
      );
    }

    final albums = await PhotoManager.getAssetPathList(
      onlyAll: true,
      type: RequestType.image,
    );

    if (albums.isEmpty) {
      yield state.copyWith(
        status: ScanStatus.completed,
        totalDiscovered: 0,
        matchedCount: initialMatched,
      );
      return;
    }

    final allAlbum = albums.first;
    final totalCount = await allAlbum.assetCountAsync;

    state = state.copyWith(
      status: perm == PermissionState.limited
          ? ScanStatus.limitedPermission
          : ScanStatus.scanning,
      totalDiscovered: totalCount,
      matchedCount: initialMatched,
    );
    yield state;

    if (totalCount == 0) {
      yield state.copyWith(status: ScanStatus.completed);
      return;
    }

    state = state.copyWith(status: ScanStatus.scanning);
    yield state;

    try {
      await _ai.initialize();
    } catch (e) {
      yield state.copyWith(
        status: ScanStatus.error,
        errorMessage: 'On-device AI initialization failed: $e',
      );
      return;
    }

    final totalPages = (totalCount / pageSize).ceil();
    int batchCounter = 0;

    for (var page = 0; page < totalPages; page++) {
      if (_isCancelled) {
        yield state.copyWith(status: ScanStatus.cancelled);
        return;
      }

      final assets = await allAlbum.getAssetListPaged(page: page, size: pageSize);
      for (final asset in assets) {
        while (_isPaused && !_isCancelled) {
          yield state.copyWith(status: ScanStatus.paused);
          await _resumeCompleter?.future;
        }
        if (_isCancelled) {
          yield state.copyWith(status: ScanStatus.cancelled);
          return;
        }
        if (state.status == ScanStatus.paused) {
          state = state.copyWith(status: ScanStatus.scanning);
          yield state;
        }

        final file = await asset.file;
        final fileName = file != null ? p.basename(file.path) : asset.id;

        if (file == null || !file.existsSync()) {
          state = state.copyWith(
            processedCount: state.processedCount + 1,
            failedCount: state.failedCount + 1,
            currentFileName: fileName,
          );
          yield state;
          continue;
        }

        try {
          final bytes = await file.readAsBytes();
          final fileHash = sha256.convert(bytes).toString();

          final alreadyScanned = await _db.hasScannedAsset(asset.id, fileHash);
          if (alreadyScanned) {
            state = state.copyWith(
              processedCount: state.processedCount + 1,
              skippedAlreadyScanned: state.skippedAlreadyScanned + 1,
              currentFileName: fileName,
            );
            yield state;
            continue;
          }

          final isRejected = await _db.isRejectedPhoto(asset.id, fileHash);
          final analysis = await _ai.analyzeGalleryPhoto(
            filePath: file.path,
            userEmbedding: userEmbedding,
            matchThreshold: threshold,
            referenceOccasion: refOccasion,
            referenceLabels: refLabels,
          );

          final now = DateTime.now();
          final matched = !isRejected && analysis.isMatchedUser;
          final record = ScannedPhotoModel(
            id: 'photo_${fileHash.substring(0, 16)}_${asset.id.hashCode.abs()}',
            deviceAssetId: asset.id,
            filePath: file.path,
            thumbnailPath: analysis.thumbnailPath,
            sha256: analysis.sha256,
            width: analysis.width,
            height: analysis.height,
            faceCount: analysis.faces.length,
            occasion: analysis.occasion.occasion,
            occasionConfidence: analysis.occasion.confidence,
            labels: analysis.occasion.detectedLabels,
            isMatchedUser: matched,
            bestSimilarity: analysis.bestSimilarity,
            isRejectedMatch: isRejected,
            takenAt: asset.createDateTime,
            createdAt: now,
          );

          await _db.saveScannedPhoto(
            photo: record,
            faceEmbeddings: analysis.faces,
          );

          state = state.copyWith(
            processedCount: state.processedCount + 1,
            matchedCount: matched ? state.matchedCount + 1 : state.matchedCount,
            currentFileName: fileName,
          );
          yield state;
        } catch (_) {
          state = state.copyWith(
            processedCount: state.processedCount + 1,
            failedCount: state.failedCount + 1,
            currentFileName: fileName,
          );
          yield state;
        }

        batchCounter++;
        if (batchCounter % EnvConfig.maxScanBatchSize == 0) {
          // Yield to UI event loop between batches so device stays cool & responsive
          await Future<void>.delayed(const Duration(milliseconds: 16));
        }
      }
    }

    yield state.copyWith(status: ScanStatus.completed);
  }

  /// Processes manually chosen local image files (used when gallery access is
  /// denied/limited or the user imports custom folders/photos).
  Stream<ScanProgressState> scanManualFiles(List<String> filePaths) async* {
    resetFlags();
    var state = ScanProgressState(
      status: ScanStatus.scanning,
      totalDiscovered: filePaths.length,
    );
    yield state;

    if (filePaths.isEmpty) {
      yield state.copyWith(status: ScanStatus.completed);
      return;
    }

    final profile = await _db.getUserProfile();
    final userEmbedding = await _db.loadFaceProfileEmbedding();
    final threshold = profile?.thresholdMode.threshold ?? 0.36;
    final refOccasion = await _storage?.getRecognizedOccasion();
    final refLabels = await _storage?.getRecognizedLabels() ?? const [];

    try {
      await _ai.initialize();
    } catch (e) {
      yield state.copyWith(
        status: ScanStatus.error,
        errorMessage: 'On-device AI initialization failed: $e',
      );
      return;
    }

    for (final path in filePaths) {
      while (_isPaused && !_isCancelled) {
        yield state.copyWith(status: ScanStatus.paused);
        await _resumeCompleter?.future;
      }
      if (_isCancelled) {
        yield state.copyWith(status: ScanStatus.cancelled);
        return;
      }

      final fileName = p.basename(path);
      final file = File(path);
      if (!file.existsSync()) {
        state = state.copyWith(
          processedCount: state.processedCount + 1,
          failedCount: state.failedCount + 1,
          currentFileName: fileName,
        );
        yield state;
        continue;
      }

      try {
        final bytes = await file.readAsBytes();
        final fileHash = sha256.convert(bytes).toString();
        final alreadyScanned = await _db.hasScannedAsset(null, fileHash);
        if (alreadyScanned) {
          state = state.copyWith(
            processedCount: state.processedCount + 1,
            skippedAlreadyScanned: state.skippedAlreadyScanned + 1,
            currentFileName: fileName,
          );
          yield state;
          continue;
        }

        final isRejected = await _db.isRejectedPhoto(null, fileHash);
        final analysis = await _ai.analyzeGalleryPhoto(
          filePath: path,
          userEmbedding: userEmbedding,
          matchThreshold: threshold,
          referenceOccasion: refOccasion,
          referenceLabels: refLabels,
        );

        final stat = file.statSync();
        final now = DateTime.now();
        final matched = !isRejected && analysis.isMatchedUser;
        final record = ScannedPhotoModel(
          id: 'manual_${fileHash.substring(0, 18)}',
          filePath: path,
          thumbnailPath: analysis.thumbnailPath,
          sha256: analysis.sha256,
          width: analysis.width,
          height: analysis.height,
          faceCount: analysis.faces.length,
          occasion: analysis.occasion.occasion,
          occasionConfidence: analysis.occasion.confidence,
          labels: analysis.occasion.detectedLabels,
          isMatchedUser: matched,
          bestSimilarity: analysis.bestSimilarity,
          isRejectedMatch: isRejected,
          takenAt: stat.modified,
          createdAt: now,
        );

        await _db.saveScannedPhoto(
          photo: record,
          faceEmbeddings: analysis.faces,
        );

        state = state.copyWith(
          processedCount: state.processedCount + 1,
          matchedCount: matched ? state.matchedCount + 1 : state.matchedCount,
          currentFileName: fileName,
        );
        yield state;
      } catch (_) {
        state = state.copyWith(
          processedCount: state.processedCount + 1,
          failedCount: state.failedCount + 1,
          currentFileName: fileName,
        );
        yield state;
      }
    }

    yield state.copyWith(status: ScanStatus.completed);
  }
}
