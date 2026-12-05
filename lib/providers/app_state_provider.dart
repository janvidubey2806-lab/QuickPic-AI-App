import 'dart:async';
import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/occasion_summary_model.dart';
import '../models/scan_progress_model.dart';
import '../models/scanned_photo_model.dart';
import '../models/user_profile_model.dart';
import '../models/video_project_model.dart';
import '../services/cloud_sync_service.dart';
import '../services/local_db_service.dart';
import '../services/on_device_ai_service.dart';
import '../services/photo_scanner_service.dart';
import '../services/storage_service.dart';
import 'core_providers.dart';

class UserSessionState {
  final bool isInitializing;
  final UserProfileModel? profile;
  final bool onboardingCompleted;
  final int scannedCount;
  final int matchedCount;
  final int favoritesCount;
  final int videosCount;
  final bool isBusy;
  final String? errorMessage;

  const UserSessionState({
    this.isInitializing = true,
    this.profile,
    this.onboardingCompleted = false,
    this.scannedCount = 0,
    this.matchedCount = 0,
    this.favoritesCount = 0,
    this.videosCount = 0,
    this.isBusy = false,
    this.errorMessage,
  });

  bool get hasName =>
      profile != null && profile!.displayName.trim().isNotEmpty;
  bool get hasFaceProfile => profile?.hasFaceProfile == true;

  UserSessionState copyWith({
    bool? isInitializing,
    UserProfileModel? profile,
    bool clearProfile = false,
    bool? onboardingCompleted,
    int? scannedCount,
    int? matchedCount,
    int? favoritesCount,
    int? videosCount,
    bool? isBusy,
    String? errorMessage,
    bool clearError = false,
  }) {
    return UserSessionState(
      isInitializing: isInitializing ?? this.isInitializing,
      profile: clearProfile ? null : (profile ?? this.profile),
      onboardingCompleted: onboardingCompleted ?? this.onboardingCompleted,
      scannedCount: scannedCount ?? this.scannedCount,
      matchedCount: matchedCount ?? this.matchedCount,
      favoritesCount: favoritesCount ?? this.favoritesCount,
      videosCount: videosCount ?? this.videosCount,
      isBusy: isBusy ?? this.isBusy,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class UserSessionNotifier extends StateNotifier<UserSessionState> {
  final LocalDataStore _db;
  final StorageService _storage;
  final OnDeviceAiService _ai;
  final CloudSyncService? _cloudSync;

  UserSessionNotifier(this._db, this._storage, this._ai, [this._cloudSync])
      : super(const UserSessionState()) {
    initialize();
  }

  Future<void> initialize() async {
    state = state.copyWith(isInitializing: true, clearError: true);
    try {
      final profile = await _db.getUserProfile();
      final onboardingDone = await _storage.isOnboardingCompleted();
      final faceRecEnabled = await _storage.isFacialRecognitionEnabled();
      if (_db is LocalDbService) {
        // Synchronize deleted media: remove stale SQLite rows whose files no
        // longer exist on device storage.
        final all = await _db.getAllScannedPhotos();
        final db = await (_db).database;
        for (final item in all) {
          if (item.filePath.isNotEmpty && !File(item.filePath).existsSync()) {
            await db.delete(
              'scanned_photos',
              where: 'id = ?',
              whereArgs: [item.id],
            );
          }
        }
      }
      if (faceRecEnabled && profile != null && profile.hasFaceProfile) {
        final emb = await _db.loadFaceProfileEmbedding();
        if (emb != null && emb.isNotEmpty) {
          await _db.recalculateMatches(
            userEmbedding: emb,
            threshold: profile.thresholdMode.threshold,
          );
        }
      }
      final stats = await _db.getStats();
      state = state.copyWith(
        isInitializing: false,
        profile: profile,
        onboardingCompleted: onboardingDone && profile != null,
        scannedCount: stats['scanned'] ?? 0,
        matchedCount: stats['matched'] ?? 0,
        favoritesCount: stats['favorites'] ?? 0,
        videosCount: stats['videos'] ?? 0,
      );
    } catch (e) {
      state = state.copyWith(
        isInitializing: false,
        errorMessage: 'Failed to load local profile: $e',
      );
    }
  }

  Future<void> refreshStats() async {
    final profile = await _db.getUserProfile();
    final stats = await _db.getStats();
    state = state.copyWith(
      profile: profile,
      scannedCount: stats['scanned'] ?? 0,
      matchedCount: stats['matched'] ?? 0,
      favoritesCount: stats['favorites'] ?? 0,
      videosCount: stats['videos'] ?? 0,
    );
  }

  Future<void> saveDisplayName(String rawName) async {
    final cleanName = rawName.trim();
    if (cleanName.isEmpty) {
      throw Exception('Please enter your name.');
    }
    state = state.copyWith(isBusy: true, clearError: true);
    try {
      final now = DateTime.now();
      final existing = state.profile;
      final updated = (existing ??
              UserProfileModel(
                id: 'local_owner',
                displayName: cleanName,
                biometricConsentAccepted: false,
                hasFaceProfile: false,
                thresholdMode: MatchThresholdMode.balanced,
                createdAt: now,
                updatedAt: now,
              ))
          .copyWith(displayName: cleanName, updatedAt: now);

      await _db.upsertUserProfile(updated);
      state = state.copyWith(isBusy: false, profile: updated);
    } catch (e) {
      state = state.copyWith(isBusy: false, errorMessage: e.toString());
      rethrow;
    }
  }

  /// Processes any user photo (camera selfie or gallery image) on-device,
  /// extracts face embedding (if present) + scene/occasion tags, saves locally,
  /// and re-scores all already-indexed photos.
  Future<SelfieExtractionResult> registerSelfieWithConsent(String imagePath) async {
    state = state.copyWith(isBusy: true, clearError: true);
    try {
      final now = DateTime.now();
      var profile = state.profile ??
          UserProfileModel(
            id: 'local_owner',
            displayName: 'User',
            biometricConsentAccepted: true,
            biometricConsentAt: now,
            hasFaceProfile: false,
            thresholdMode: MatchThresholdMode.balanced,
            createdAt: now,
            updatedAt: now,
          );

      final result = await _ai.extractSelfieProfile(imagePath);

      profile = profile.copyWith(
        biometricConsentAccepted: true,
        biometricConsentAt: now,
        selfiePath: result.savedSelfiePath,
        hasFaceProfile: true,
        updatedAt: now,
      );

      await _db.upsertUserProfile(profile);
      if (result.embedding.isNotEmpty) {
        await _db.saveFaceProfile(embedding: result.embedding);
      }
      await _storage.saveRecognizedReference(
        occasion: result.detectedOccasion,
        labels: result.detectedLabels,
      );

      // Ensure any Admin-uploaded photos or videos that had 0 faces (or were
      // previously unindexed) get indexed with Buffalo_SC before matching.
      if (result.embedding.isNotEmpty) {
        final existing = await _db.getAllScannedPhotos();
        for (final item in existing) {
          if (!item.id.startsWith('managed_')) continue;
          if (item.faceCount > 0) continue;
          final f = File(item.filePath);
          if (!f.existsSync()) continue;
          try {
            final analysis = item.isVideo
                ? await _ai.analyzeVideoFile(
                    filePath: item.filePath,
                    userEmbedding: result.embedding,
                    matchThreshold: profile.thresholdMode.threshold,
                    knownHash: item.sha256,
                  )
                : await _ai.analyzeGalleryPhoto(
                    filePath: item.filePath,
                    userEmbedding: result.embedding,
                    matchThreshold: profile.thresholdMode.threshold,
                    knownHash: item.sha256,
                  );
            if (analysis.faces.isNotEmpty) {
              await _db.saveScannedPhoto(
                photo: item.copyWith(
                  faceCount: analysis.faces.length,
                  thumbnailPath: analysis.thumbnailPath ?? item.thumbnailPath,
                  width: analysis.width > 0 ? analysis.width : item.width,
                  height: analysis.height > 0 ? analysis.height : item.height,
                  durationMs: analysis.durationMs > 0
                      ? analysis.durationMs
                      : item.durationMs,
                ),
                faceEmbeddings: analysis.faces,
              );
            }
          } catch (_) {}
        }
      }

      // Pull latest Admin-uploaded photos & videos from Render server first
      if (_cloudSync != null) {
        try {
          await _cloudSync.syncFromCloud(_db);
        } catch (_) {}
      }

      await _db.recalculateMatches(
        userEmbedding: result.embedding,
        threshold: profile.thresholdMode.threshold,
        referenceOccasion: result.detectedOccasion,
        referenceLabels: result.detectedLabels,
      );

      await _storage.setOnboardingCompleted(true);
      await refreshStats();
      state = state.copyWith(
        isBusy: false,
        profile: profile,
        onboardingCompleted: true,
      );
      return result;
    } catch (e) {
      state = state.copyWith(isBusy: false, errorMessage: e.toString());
      rethrow;
    }
  }

  /// Syncs Admin-uploaded media from Render and re-matches against user's selfie.
  Future<int> syncCloudAndMatch() async {
    if (_cloudSync == null) return 0;
    final synced = await _cloudSync.syncFromCloud(_db);
    final profile = state.profile ?? await _db.getUserProfile();
    final userEmbedding = await _db.loadFaceProfileEmbedding();
    if (profile != null && userEmbedding != null && userEmbedding.isNotEmpty) {
      await _db.recalculateMatches(
        userEmbedding: userEmbedding,
        threshold: profile.thresholdMode.threshold,
      );
    }
    await refreshStats();
    return synced;
  }

  Future<void> updateThresholdMode(MatchThresholdMode mode) async {
    final profile = state.profile;
    if (profile == null) return;

    state = state.copyWith(isBusy: true, clearError: true);
    try {
      final updated = profile.copyWith(
        thresholdMode: mode,
        updatedAt: DateTime.now(),
      );
      await _db.upsertUserProfile(updated);
      final emb = await _db.loadFaceProfileEmbedding();
      if (emb != null) {
        await _db.recalculateMatches(
          userEmbedding: emb,
          threshold: mode.threshold,
        );
      }
      await refreshStats();
      state = state.copyWith(isBusy: false, profile: updated);
    } catch (e) {
      state = state.copyWith(isBusy: false, errorMessage: e.toString());
    }
  }

  Future<void> completeOnboarding() async {
    await _storage.setOnboardingCompleted(true);
    state = state.copyWith(onboardingCompleted: true);
  }

  Future<void> deleteFacialProfile() async {
    state = state.copyWith(isBusy: true, clearError: true);
    try {
      await _db.deleteFacialProfile();
      await refreshStats();
      state = state.copyWith(isBusy: false);
    } catch (e) {
      state = state.copyWith(isBusy: false, errorMessage: e.toString());
      rethrow;
    }
  }

  Future<void> deleteAllLocalData() async {
    state = state.copyWith(isBusy: true, clearError: true);
    try {
      await _db.deleteAllAppData();
      await _storage.clearAll();
      state = const UserSessionState(
        isInitializing: false,
        onboardingCompleted: false,
      );
    } catch (e) {
      state = state.copyWith(isBusy: false, errorMessage: e.toString());
      rethrow;
    }
  }
}

final userSessionProvider =
    StateNotifierProvider<UserSessionNotifier, UserSessionState>((ref) {
  return UserSessionNotifier(
    ref.read(localDbServiceProvider),
    ref.read(storageServiceProvider),
    ref.read(onDeviceAiServiceProvider),
    ref.read(cloudSyncServiceProvider),
  );
});

class ScanController extends StateNotifier<ScanProgressState> {
  final PhotoScannerService _scanner;
  final Ref _ref;
  StreamSubscription<ScanProgressState>? _sub;

  ScanController(this._scanner, this._ref) : super(const ScanProgressState());

  Future<void> startGalleryScan() async {
    await _sub?.cancel();
    _sub = _scanner.scanDeviceGallery().listen(
      (nextState) async {
        state = nextState;
        if (nextState.status == ScanStatus.completed ||
            nextState.status == ScanStatus.cancelled) {
          await _ref.read(userSessionProvider.notifier).refreshStats();
          _ref.invalidate(myPhotosProvider);
          _ref.invalidate(occasionSummariesProvider);
        }
      },
      onError: (Object err) {
        state = state.copyWith(
          status: ScanStatus.error,
          errorMessage: err.toString(),
        );
      },
    );
  }

  Future<void> scanManualFiles(List<String> filePaths) async {
    await _sub?.cancel();
    _sub = _scanner.scanManualFiles(filePaths).listen(
      (nextState) async {
        state = nextState;
        if (nextState.status == ScanStatus.completed ||
            nextState.status == ScanStatus.cancelled) {
          await _ref.read(userSessionProvider.notifier).refreshStats();
          _ref.invalidate(myPhotosProvider);
          _ref.invalidate(occasionSummariesProvider);
        }
      },
      onError: (Object err) {
        state = state.copyWith(
          status: ScanStatus.error,
          errorMessage: err.toString(),
        );
      },
    );
  }

  void pause() => _scanner.pause();
  void resume() => _scanner.resume();
  void cancel() => _scanner.cancel();

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}

final scanControllerProvider =
    StateNotifierProvider<ScanController, ScanProgressState>((ref) {
  return ScanController(ref.read(photoScannerServiceProvider), ref);
});

class MyPhotosFilterState {
  final String occasion;
  final bool favoritesOnly;
  final bool newestFirst;

  const MyPhotosFilterState({
    this.occasion = 'All',
    this.favoritesOnly = false,
    this.newestFirst = true,
  });

  MyPhotosFilterState copyWith({
    String? occasion,
    bool? favoritesOnly,
    bool? newestFirst,
  }) {
    return MyPhotosFilterState(
      occasion: occasion ?? this.occasion,
      favoritesOnly: favoritesOnly ?? this.favoritesOnly,
      newestFirst: newestFirst ?? this.newestFirst,
    );
  }
}

final myPhotosFilterProvider =
    StateProvider<MyPhotosFilterState>((ref) => const MyPhotosFilterState());

final myPhotosProvider = FutureProvider<List<ScannedPhotoModel>>((ref) async {
  final db = ref.read(localDbServiceProvider);
  final filter = ref.watch(myPhotosFilterProvider);
  return db.getMatchedPhotos(
    occasion: filter.occasion,
    favoritesOnly: filter.favoritesOnly,
    newestFirst: filter.newestFirst,
  );
});

final occasionSummariesProvider =
    FutureProvider<List<OccasionSummaryModel>>((ref) async {
  final db = ref.read(localDbServiceProvider);
  return db.getOccasionSummaries();
});

final videoProjectsProvider =
    FutureProvider<List<VideoProjectModel>>((ref) async {
  final db = ref.read(localDbServiceProvider);
  return db.getVideoProjects();
});
