import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../models/admin_models.dart';
import '../models/music_recommendation_model.dart';
import '../models/scanned_photo_model.dart';
import '../services/biometric_crypto_service.dart';
import '../services/cloud_sync_service.dart';
import '../services/local_db_service.dart';
import '../services/on_device_ai_service.dart';
import '../services/storage_service.dart';
import 'app_state_provider.dart';
import 'core_providers.dart';

class AdminAuthState {
  final bool isInitializing;
  final AdminAccountModel? account;
  final bool isBusy;
  final String? errorMessage;

  const AdminAuthState({
    this.isInitializing = true,
    this.account,
    this.isBusy = false,
    this.errorMessage,
  });

  bool get isAuthenticated => account != null;
  bool get mustChangePassword => account?.mustChangePassword == true;

  AdminAuthState copyWith({
    bool? isInitializing,
    AdminAccountModel? account,
    bool clearAccount = false,
    bool? isBusy,
    String? errorMessage,
    bool clearError = false,
  }) {
    return AdminAuthState(
      isInitializing: isInitializing ?? this.isInitializing,
      account: clearAccount ? null : (account ?? this.account),
      isBusy: isBusy ?? this.isBusy,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class AdminAuthNotifier extends StateNotifier<AdminAuthState> {
  final LocalDataStore _db;
  final StorageService _storage;
  int _failedAttempts = 0;
  DateTime? _lockedUntil;

  AdminAuthNotifier(this._db, this._storage) : super(const AdminAuthState()) {
    restoreSession();
  }

  Future<void> restoreSession() async {
    state = state.copyWith(isInitializing: true, clearError: true);
    try {
      final username = await _storage.getAdminSessionUsername();
      if (username == null || username.isEmpty) {
        state = state.copyWith(isInitializing: false, clearAccount: true);
        return;
      }
      final account = await _db.getAdminByUsername(username);
      state = state.copyWith(isInitializing: false, account: account);
    } catch (_) {
      state = state.copyWith(isInitializing: false, clearAccount: true);
    }
  }

  Future<bool> login(String username, String password) async {
    if (_lockedUntil != null && DateTime.now().isBefore(_lockedUntil!)) {
      final secsLeft = _lockedUntil!.difference(DateTime.now()).inSeconds + 1;
      state = state.copyWith(
        isBusy: false,
        clearAccount: true,
        errorMessage:
            'Too many failed login attempts. Try again in ${secsLeft}s.',
      );
      return false;
    }

    state = state.copyWith(isBusy: true, clearError: true);
    try {
      final account = await _db.verifyAdminCredentials(
        username: username,
        password: password,
      );
      if (account == null) {
        _failedAttempts++;
        if (_failedAttempts >= 5) {
          _lockedUntil = DateTime.now().add(const Duration(seconds: 60));
          _failedAttempts = 0;
          await _db.logAdminActivity(
            'Admin Lockout',
            '5 failed attempts — locked for 60s',
          );
          state = state.copyWith(
            isBusy: false,
            clearAccount: true,
            errorMessage:
                'Too many failed attempts. Account temporarily locked for 60 seconds.',
          );
        } else {
          final remaining = 5 - _failedAttempts;
          state = state.copyWith(
            isBusy: false,
            clearAccount: true,
            errorMessage:
                'Invalid administrator username or password. ($remaining attempt(s) left)',
          );
        }
        return false;
      }
      _failedAttempts = 0;
      _lockedUntil = null;
      await _storage.saveAdminSession(
        username: account.username,
        token: BiometricCryptoService.generateSessionToken(),
      );
      await _db.logAdminActivity('Admin Sign-In', 'Signed in as ${account.username}');
      state = state.copyWith(isBusy: false, account: account);
      return true;
    } catch (e) {
      state = state.copyWith(
        isBusy: false,
        clearAccount: true,
        errorMessage: 'Login failed: $e',
      );
      return false;
    }
  }

  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    final current = state.account;
    if (current == null) {
      throw Exception('Administrator authentication required.');
    }
    state = state.copyWith(isBusy: true, clearError: true);
    try {
      await _db.changeAdminPassword(
        username: current.username,
        currentPassword: currentPassword,
        newPassword: newPassword,
      );
      final refreshed = await _db.getAdminByUsername(current.username);
      state = state.copyWith(isBusy: false, account: refreshed);
    } catch (e) {
      state = state.copyWith(
        isBusy: false,
        errorMessage: e.toString().replaceFirst('Exception: ', ''),
      );
      rethrow;
    }
  }

  Future<void> logout() async {
    final username = state.account?.username;
    if (username != null) {
      try {
        await _db.logAdminActivity('Admin Logout', 'Signed out ($username)');
      } catch (_) {}
    }
    await _storage.clearAdminSession();
    state = const AdminAuthState(isInitializing: false);
  }
}

final adminAuthProvider =
    StateNotifierProvider<AdminAuthNotifier, AdminAuthState>((ref) {
  return AdminAuthNotifier(
    ref.read(localDbServiceProvider),
    ref.read(storageServiceProvider),
  );
});

final adminCategoryFilterProvider = StateProvider<String>((ref) => 'All');
final adminSearchQueryProvider = StateProvider<String>((ref) => '');

final adminCategoriesProvider =
    FutureProvider<List<AdminCategoryModel>>((ref) async {
  return ref.read(localDbServiceProvider).getCategories();
});

final adminManagedPhotosProvider =
    FutureProvider<List<ManagedPhotoModel>>((ref) async {
  final category = ref.watch(adminCategoryFilterProvider);
  final query = ref.watch(adminSearchQueryProvider);
  return ref.read(localDbServiceProvider).getManagedPhotos(
        category: category,
        query: query,
      );
});

final adminMusicMetadataProvider =
    FutureProvider<List<MusicTrackModel>>((ref) async {
  return ref.read(localDbServiceProvider).getMusicMetadata();
});

final adminStatsProvider = FutureProvider<Map<String, int>>((ref) async {
  return ref.read(localDbServiceProvider).getStats();
});

final adminRecentActivityProvider =
    FutureProvider<List<AdminActivityModel>>((ref) async {
  return ref.read(localDbServiceProvider).getRecentAdminActivity();
});

class AdminUploadResult {
  final int uploaded;
  final int duplicatesSkipped;
  final int failed;
  final int facesIndexed;
  final String? firstError;

  const AdminUploadResult({
    required this.uploaded,
    required this.duplicatesSkipped,
    required this.failed,
    this.facesIndexed = 0,
    this.firstError,
  });
}

class AdminPhotoManagerService {
  final LocalDataStore _db;
  final OnDeviceAiService _ai;
  final CloudSyncService? _cloudSync;

  AdminPhotoManagerService(this._db, this._ai, [this._cloudSync]);

  /// Copies selected local files into internal storage, avoids SHA-256 duplicates,
  /// runs SFace + ML Kit occasion analysis, and indexes into SQLite.
  Future<AdminUploadResult> uploadPhotos({
    required List<String> sourcePaths,
    required String categoryName,
    String titlePrefix = '',
    String description = '',
  }) async {
    final appDir = await getApplicationSupportDirectory();
    final managedDir = Directory(p.join(appDir.path, 'admin_managed'));
    if (!managedDir.existsSync()) {
      managedDir.createSync(recursive: true);
    }

    final profile = await _db.getUserProfile();
    final userEmbedding = await _db.loadFaceProfileEmbedding();
    final threshold = profile?.thresholdMode.threshold ?? 0.44;

    int uploaded = 0;
    int duplicates = 0;
    int failed = 0;
    int facesIndexed = 0;
    String? firstError;

    for (final srcPath in sourcePaths) {
      final srcFile = File(srcPath);
      if (!srcFile.existsSync()) {
        failed++;
        firstError ??= 'Selected file not readable: $srcPath';
        continue;
      }
      try {
        final rawBytes = await srcFile.readAsBytes();
        final fileHash = sha256.convert(rawBytes).toString();
        if (await _db.hasManagedPhotoSha(fileHash)) {
          duplicates++;
          continue;
        }

        final ext = p.extension(srcPath).isEmpty ? '.jpg' : p.extension(srcPath);
        final id = 'adm_${fileHash.substring(0, 16)}';
        final storedPath = p.join(managedDir.path, '$id$ext');
        try {
          await srcFile.copy(storedPath);
        } catch (_) {
          await File(storedPath).writeAsBytes(rawBytes, flush: true);
        }

        // Run AI analysis – if ML Kit crashes (e.g. R8 stripping), we still
        // save the photo with fallback values so upload never silently drops photos.
        PhotoAnalysisOutput? analysis;
        String? analysisError;
        try {
          analysis = await _ai.analyzeGalleryPhoto(
            filePath: storedPath,
            userEmbedding: userEmbedding,
            matchThreshold: threshold,
            knownHash: fileHash,
          );
        } catch (aiErr) {
          analysisError = aiErr.toString();
        }

        final effectiveTitle = titlePrefix.trim().isNotEmpty
            ? (sourcePaths.length > 1
                ? '${titlePrefix.trim()} #${uploaded + 1}'
                : titlePrefix.trim())
            : p.basenameWithoutExtension(srcPath);

        final chosenCat = categoryName.trim().isEmpty
            ? (analysis?.occasion.occasion ?? 'Other Celebrations')
            : categoryName;
        final now = DateTime.now();

        final managed = ManagedPhotoModel(
          id: id,
          filePath: storedPath,
          thumbnailPath: analysis?.thumbnailPath,
          sha256: fileHash,
          title: effectiveTitle,
          description: description.trim(),
          categoryName: chosenCat,
          aiOccasion: analysis?.occasion.occasion ?? 'Other Celebrations',
          aiConfidence: analysis?.occasion.confidence ?? 0.0,
          tags: analysis?.occasion.detectedLabels ?? [],
          faceCount: analysis?.faces.length ?? 0,
          createdAt: now,
        );

        final indexRecord = ScannedPhotoModel(
          id: 'managed_$id',
          filePath: storedPath,
          thumbnailPath: analysis?.thumbnailPath,
          sha256: fileHash,
          width: analysis?.width ?? 0,
          height: analysis?.height ?? 0,
          faceCount: analysis?.faces.length ?? 0,
          occasion: analysis?.occasion.occasion ?? 'Other Celebrations',
          occasionConfidence: analysis?.occasion.confidence ?? 0.0,
          labels: analysis?.occasion.detectedLabels ?? [],
          userCorrectedOccasion: chosenCat,
          isMatchedUser: analysis?.isMatchedUser ?? false,
          bestSimilarity: analysis?.bestSimilarity,
          takenAt: now,
          createdAt: now,
        );

        await _db.saveManagedPhoto(
          managedPhoto: managed,
          indexRecord: indexRecord,
          faceEmbeddings: analysis?.faces ?? [],
        );
        if (_cloudSync != null) {
          await _cloudSync.uploadManagedMedia(
            managed: managed,
            indexRecord: indexRecord,
            faces: analysis?.faces ?? [],
          );
        }
        // Record AI error as firstError hint but still count as uploaded
        if (analysisError != null) {
          firstError ??= 'AI analysis limited (photo saved): $analysisError';
        }
        facesIndexed += analysis?.faces.length ?? 0;
        uploaded++;
      } catch (e) {
        failed++;
        firstError ??= e.toString().replaceFirst('Exception: ', '');
      }
    }

    return AdminUploadResult(
      uploaded: uploaded,
      duplicatesSkipped: duplicates,
      failed: failed,
      facesIndexed: facesIndexed,
      firstError: firstError,
    );
  }

  /// Copies selected video files into internal storage, extracts frames via
  /// Android MediaMetadataRetriever, indexes all faces with buffalo_sc, and
  /// saves into SQLite so matched users receive videos containing their face.
  Future<AdminUploadResult> uploadVideos({
    required List<String> sourcePaths,
    required String categoryName,
    String titlePrefix = '',
    String description = '',
  }) async {
    final appDir = await getApplicationSupportDirectory();
    final managedDir = Directory(p.join(appDir.path, 'admin_managed'));
    if (!managedDir.existsSync()) {
      managedDir.createSync(recursive: true);
    }

    final profile = await _db.getUserProfile();
    final userEmbedding = await _db.loadFaceProfileEmbedding();
    final threshold = profile?.thresholdMode.threshold ?? 0.44;

    int uploaded = 0;
    int duplicates = 0;
    int failed = 0;
    int facesIndexed = 0;
    String? firstError;

    for (final srcPath in sourcePaths) {
      final srcFile = File(srcPath);
      if (!srcFile.existsSync()) {
        failed++;
        firstError ??= 'Selected video not readable: $srcPath';
        continue;
      }
      try {
        final fileHash = (await sha256.bind(srcFile.openRead()).first).toString();
        if (await _db.hasManagedPhotoSha(fileHash)) {
          duplicates++;
          continue;
        }

        final ext = p.extension(srcPath).isEmpty ? '.mp4' : p.extension(srcPath);
        final id = 'vid_${fileHash.substring(0, 16)}';
        final storedPath = p.join(managedDir.path, '$id$ext');
        try {
          await srcFile.copy(storedPath);
        } catch (_) {
          await srcFile.openRead().pipe(File(storedPath).openWrite());
        }

        PhotoAnalysisOutput? analysis;
        String? analysisError;
        try {
          analysis = await _ai.analyzeVideoFile(
            filePath: storedPath,
            userEmbedding: userEmbedding,
            matchThreshold: threshold,
            knownHash: fileHash,
          );
        } catch (aiErr) {
          analysisError = aiErr.toString();
        }

        final effectiveTitle = titlePrefix.trim().isNotEmpty
            ? (sourcePaths.length > 1
                ? '${titlePrefix.trim()} #${uploaded + 1}'
                : titlePrefix.trim())
            : p.basenameWithoutExtension(srcPath);

        final chosenCat = categoryName.trim().isEmpty
            ? (analysis?.occasion.occasion ?? 'Other Celebrations')
            : categoryName;
        final now = DateTime.now();

        final managed = ManagedPhotoModel(
          id: id,
          filePath: storedPath,
          thumbnailPath: analysis?.thumbnailPath,
          sha256: fileHash,
          title: effectiveTitle,
          description: description.trim(),
          categoryName: chosenCat,
          aiOccasion: analysis?.occasion.occasion ?? 'Other Celebrations',
          aiConfidence: analysis?.occasion.confidence ?? 0.0,
          tags: analysis?.occasion.detectedLabels ?? [],
          faceCount: analysis?.faces.length ?? 0,
          mediaType: 'video',
          durationMs: analysis?.durationMs ?? 0,
          createdAt: now,
        );

        final indexRecord = ScannedPhotoModel(
          id: 'managed_$id',
          filePath: storedPath,
          thumbnailPath: analysis?.thumbnailPath,
          sha256: fileHash,
          width: analysis?.width ?? 0,
          height: analysis?.height ?? 0,
          faceCount: analysis?.faces.length ?? 0,
          occasion: analysis?.occasion.occasion ?? 'Other Celebrations',
          occasionConfidence: analysis?.occasion.confidence ?? 0.0,
          labels: analysis?.occasion.detectedLabels ?? [],
          userCorrectedOccasion: chosenCat,
          isMatchedUser: analysis?.isMatchedUser ?? false,
          bestSimilarity: analysis?.bestSimilarity,
          mediaType: 'video',
          durationMs: analysis?.durationMs ?? 0,
          clipStartMs: analysis?.clipStartMs,
          clipEndMs: analysis?.clipEndMs,
          takenAt: now,
          createdAt: now,
        );

        await _db.saveManagedPhoto(
          managedPhoto: managed,
          indexRecord: indexRecord,
          faceEmbeddings: analysis?.faces ?? [],
        );
        if (_cloudSync != null) {
          await _cloudSync.uploadManagedMedia(
            managed: managed,
            indexRecord: indexRecord,
            faces: analysis?.faces ?? [],
          );
        }
        if (analysisError != null) {
          firstError ??= 'AI video analysis limited (video saved): $analysisError';
        }
        facesIndexed += analysis?.faces.length ?? 0;
        uploaded++;
      } catch (e) {
        failed++;
        firstError ??= e.toString().replaceFirst('Exception: ', '');
      }
    }

    return AdminUploadResult(
      uploaded: uploaded,
      duplicatesSkipped: duplicates,
      failed: failed,
      facesIndexed: facesIndexed,
      firstError: firstError,
    );
  }

  /// Re-runs Buffalo_SC face detection & embedding on all Admin-uploaded photos
  /// and videos so every uploaded item has fresh 512-D embeddings for matching.
  Future<({int processed, int facesIndexed})> reindexAllManagedMedia() async {
    final allManaged = await _db.getManagedPhotos();
    final profile = await _db.getUserProfile();
    final userEmbedding = await _db.loadFaceProfileEmbedding();
    final threshold = profile?.thresholdMode.threshold ?? 0.44;

    int processed = 0;
    int facesIndexed = 0;

    for (final item in allManaged) {
      final f = File(item.filePath);
      if (!f.existsSync()) continue;
      try {
        final analysis = item.isVideo
            ? await _ai.analyzeVideoFile(
                filePath: item.filePath,
                userEmbedding: userEmbedding,
                matchThreshold: threshold,
                knownHash: item.sha256,
              )
            : await _ai.analyzeGalleryPhoto(
                filePath: item.filePath,
                userEmbedding: userEmbedding,
                matchThreshold: threshold,
                knownHash: item.sha256,
              );

        final updatedManaged = ManagedPhotoModel(
          id: item.id,
          filePath: item.filePath,
          thumbnailPath: analysis.thumbnailPath ?? item.thumbnailPath,
          sha256: item.sha256,
          title: item.title,
          description: item.description,
          categoryName: item.categoryName,
          aiOccasion: analysis.occasion.occasion,
          aiConfidence: analysis.occasion.confidence,
          tags: analysis.occasion.detectedLabels,
          faceCount: analysis.faces.length,
          mediaType: item.mediaType,
          durationMs: analysis.durationMs > 0 ? analysis.durationMs : item.durationMs,
          createdAt: item.createdAt,
        );

        final indexRecord = ScannedPhotoModel(
          id: 'managed_${item.id}',
          filePath: item.filePath,
          thumbnailPath: analysis.thumbnailPath ?? item.thumbnailPath,
          sha256: item.sha256,
          width: analysis.width,
          height: analysis.height,
          faceCount: analysis.faces.length,
          occasion: analysis.occasion.occasion,
          occasionConfidence: analysis.occasion.confidence,
          labels: analysis.occasion.detectedLabels,
          userCorrectedOccasion: item.categoryName,
          isMatchedUser: analysis.isMatchedUser,
          bestSimilarity: analysis.bestSimilarity,
          mediaType: item.mediaType,
          durationMs: analysis.durationMs > 0 ? analysis.durationMs : item.durationMs,
          clipStartMs: analysis.clipStartMs,
          clipEndMs: analysis.clipEndMs,
          takenAt: item.createdAt,
          createdAt: item.createdAt,
        );

        await _db.saveManagedPhoto(
          managedPhoto: updatedManaged,
          indexRecord: indexRecord,
          faceEmbeddings: analysis.faces,
        );
        if (_cloudSync != null) {
          await _cloudSync.uploadManagedMedia(
            managed: updatedManaged,
            indexRecord: indexRecord,
            faces: analysis.faces,
          );
        }
        facesIndexed += analysis.faces.length;
        processed++;
      } catch (_) {}
    }

    return (processed: processed, facesIndexed: facesIndexed);
  }
}

final adminPhotoManagerServiceProvider =
    Provider<AdminPhotoManagerService>((ref) {
  return AdminPhotoManagerService(
    ref.read(localDbServiceProvider),
    ref.read(onDeviceAiServiceProvider),
    ref.read(cloudSyncServiceProvider),
  );
});

/// Helper to refresh both Admin and User providers after local DB changes.
void invalidateAllPhotoAndAdminProviders(WidgetRef ref) {
  ref.invalidate(adminStatsProvider);
  ref.invalidate(adminManagedPhotosProvider);
  ref.invalidate(adminCategoriesProvider);
  ref.invalidate(adminRecentActivityProvider);
  ref.invalidate(adminMusicMetadataProvider);
  ref.invalidate(myPhotosProvider);
  ref.invalidate(occasionSummariesProvider);
}
