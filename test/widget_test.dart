import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quickpic/app.dart';
import 'package:quickpic/models/admin_models.dart';
import 'package:quickpic/models/music_recommendation_model.dart';
import 'package:quickpic/models/occasion_summary_model.dart';
import 'package:quickpic/models/scanned_photo_model.dart';
import 'package:quickpic/models/user_profile_model.dart';
import 'package:quickpic/models/video_project_model.dart';
import 'package:quickpic/providers/core_providers.dart';
import 'package:quickpic/routing/app_router.dart';
import 'package:quickpic/services/biometric_crypto_service.dart';
import 'package:quickpic/services/local_db_service.dart';
import 'package:quickpic/services/music_catalog_service.dart';
import 'package:quickpic/services/storage_service.dart';
import 'package:quickpic/shared/widgets/admin_bottom_nav.dart';
import 'package:quickpic/shared/widgets/app_bottom_nav.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _InMemoryStorageService extends StorageService {
  String? _theme;
  String? _key;
  String? _adminUser;
  String? _adminToken;
  bool onboarded;
  bool _scannedOnce = false;

  _InMemoryStorageService({this.onboarded = false});

  @override
  Future<String?> getBiometricMasterKeyBase64() async => _key;

  @override
  Future<void> saveBiometricMasterKeyBase64(String base64Key) async {
    _key = base64Key;
  }

  @override
  Future<void> deleteBiometricMasterKey() async => _key = null;

  @override
  Future<void> saveAdminSession({
    required String username,
    required String token,
  }) async {
    _adminUser = username;
    _adminToken = token;
  }

  @override
  Future<String?> getAdminSessionUsername() async {
    if (_adminToken == null || _adminToken!.isEmpty) return null;
    return _adminUser;
  }

  @override
  Future<void> clearAdminSession() async {
    _adminUser = null;
    _adminToken = null;
  }

  @override
  Future<String?> getThemeMode() async => _theme;

  @override
  Future<void> setThemeMode(String mode) async => _theme = mode;

  @override
  Future<bool> isOnboardingCompleted() async => onboarded;

  @override
  Future<void> setOnboardingCompleted(bool value) async => onboarded = value;

  @override
  Future<bool> isScanCompletedOnce() async => _scannedOnce;

  @override
  Future<void> setScanCompletedOnce(bool value) async => _scannedOnce = value;

  @override
  Future<void> clearAll() async {
    _key = null;
    onboarded = false;
    _scannedOnce = false;
    _adminUser = null;
    _adminToken = null;
  }
}

class _FakeLocalDataStore implements LocalDataStore {
  UserProfileModel? profile;
  List<double>? embedding;
  final List<ScannedPhotoModel> photos = [];
  final Map<String, List<DetectedFaceEmbedding>> photoFaces = {};
  final Set<String> rejectedIds = {};
  final List<VideoProjectModel> videos = [];

  String _adminSalt = BiometricCryptoService.initialAdminSaltBase64;
  String _adminHash = BiometricCryptoService.initialAdminHashBase64;
  bool _mustChangePassword = true;

  final List<AdminCategoryModel> categories = [
    AdminCategoryModel(
      id: 'cat_birthday',
      name: 'Birthday',
      description: 'Birthday cakes & balloons',
      isDefault: true,
      createdAt: DateTime(2026),
    ),
    AdminCategoryModel(
      id: 'cat_anniversary',
      name: 'Anniversary',
      description: 'Milestone celebrations',
      isDefault: true,
      createdAt: DateTime(2026),
    ),
    AdminCategoryModel(
      id: 'cat_wedding',
      name: 'Wedding',
      description: 'Ceremony & mandap portraits',
      isDefault: true,
      createdAt: DateTime(2026),
    ),
    AdminCategoryModel(
      id: 'cat_travel',
      name: 'Travel',
      description: 'Beaches & sightseeing',
      isDefault: true,
      createdAt: DateTime(2026),
    ),
    AdminCategoryModel(
      id: 'cat_family',
      name: 'Family',
      description: 'Family gatherings',
      isDefault: true,
      createdAt: DateTime(2026),
    ),
    AdminCategoryModel(
      id: 'cat_celebrations',
      name: 'Other Celebrations',
      description: 'Festivals & special events',
      isDefault: true,
      createdAt: DateTime(2026),
    ),
  ];

  final List<ManagedPhotoModel> managedPhotos = [];
  final List<MusicTrackModel> musicTracks =
      List<MusicTrackModel>.from(MusicCatalogService.tracks);
  final List<AdminActivityModel> activityLog = [];

  _FakeLocalDataStore({this.profile, List<ScannedPhotoModel>? initialPhotos}) {
    if (initialPhotos != null) {
      photos.addAll(initialPhotos);
    }
  }

  @override
  Future<UserProfileModel?> getUserProfile() async => profile;

  @override
  Future<UserProfileModel> upsertUserProfile(UserProfileModel p) async {
    profile = p;
    return p;
  }

  @override
  Future<void> saveFaceProfile({
    required List<double> embedding,
    String modelVersion = 'sface_2021dec',
  }) async {
    this.embedding = embedding;
    if (profile != null) {
      profile = profile!.copyWith(hasFaceProfile: true);
    }
  }

  @override
  Future<List<double>?> loadFaceProfileEmbedding() async => embedding;

  @override
  Future<void> deleteFacialProfile() async {
    embedding = null;
    if (profile != null) {
      profile = profile!.copyWith(hasFaceProfile: false, clearSelfie: true);
    }
    for (var i = 0; i < photos.length; i++) {
      photos[i] = photos[i].copyWith(isMatchedUser: false);
    }
  }

  @override
  Future<bool> hasScannedAsset(String? deviceAssetId, String sha256) async {
    return photos.any(
      (p) =>
          (deviceAssetId != null && p.deviceAssetId == deviceAssetId) ||
          p.sha256 == sha256,
    );
  }

  @override
  Future<bool> isRejectedPhoto(String? deviceAssetId, String sha256) async {
    return photos.any(
      (p) =>
          rejectedIds.contains(p.id) &&
          ((deviceAssetId != null && p.deviceAssetId == deviceAssetId) ||
              p.sha256 == sha256),
    );
  }

  @override
  Future<void> saveScannedPhoto({
    required ScannedPhotoModel photo,
    required List<DetectedFaceEmbedding> faceEmbeddings,
  }) async {
    photos.removeWhere((p) => p.id == photo.id);
    photos.add(photo);
    photoFaces[photo.id] = faceEmbeddings;
  }

  @override
  Future<List<ScannedPhotoModel>> getMatchedPhotos({
    String? occasion,
    bool favoritesOnly = false,
    bool newestFirst = true,
  }) async {
    final res = photos.where((p) {
      if (!p.isMatchedUser || p.isRejectedMatch) return false;
      if (favoritesOnly && !p.isFavorited) return false;
      if (occasion != null &&
          occasion.isNotEmpty &&
          occasion != 'All' &&
          p.effectiveOccasion != occasion) {
        return false;
      }
      return true;
    }).toList();
    res.sort(
      (a, b) => newestFirst
          ? b.takenAt.compareTo(a.takenAt)
          : a.takenAt.compareTo(b.takenAt),
    );
    return res;
  }

  @override
  Future<List<ScannedPhotoModel>> getAllScannedPhotos({
    bool newestFirst = true,
  }) async =>
      List<ScannedPhotoModel>.from(photos);

  @override
  Future<ScannedPhotoModel?> getPhotoById(String photoId) async {
    for (final p in photos) {
      if (p.id == photoId) return p;
    }
    return null;
  }

  @override
  Future<void> toggleFavorite(String photoId, bool isFavorited) async {
    final idx = photos.indexWhere((p) => p.id == photoId);
    if (idx != -1) {
      photos[idx] = photos[idx].copyWith(isFavorited: isFavorited);
    }
  }

  @override
  Future<void> rejectMatch(String photoId) async {
    rejectedIds.add(photoId);
    final idx = photos.indexWhere((p) => p.id == photoId);
    if (idx != -1) {
      photos[idx] =
          photos[idx].copyWith(isRejectedMatch: true, isMatchedUser: false);
    }
  }

  @override
  Future<void> updateUserOccasion(String photoId, String occasion) async {
    final idx = photos.indexWhere((p) => p.id == photoId);
    if (idx != -1) {
      photos[idx] = photos[idx].copyWith(userCorrectedOccasion: occasion);
    }
  }

  @override
  Future<int> recalculateMatches({
    required List<double> userEmbedding,
    required double threshold,
    String? referenceOccasion,
    List<String> referenceLabels = const [],
  }) async {
    int count = 0;
    for (var i = 0; i < photos.length; i++) {
      final p = photos[i];
      if (p.isRejectedMatch) continue;
      final faces = photoFaces[p.id] ?? const [];
      double? best;
      for (final f in faces) {
        final sim =
            BiometricCryptoService.cosineSimilarity(userEmbedding, f.embedding);
        if (best == null || sim > best) best = sim;
      }
      final matched = best != null && best >= threshold;
      if (matched) count++;
      photos[i] = p.copyWith(isMatchedUser: matched, bestSimilarity: best);
    }
    return count;
  }

  @override
  Future<List<OccasionSummaryModel>> getOccasionSummaries() async {
    final matched = await getMatchedPhotos();
    final grouped = <String, List<ScannedPhotoModel>>{};
    for (final m in matched) {
      grouped.putIfAbsent(m.effectiveOccasion, () => []).add(m);
    }
    return grouped.entries.map((entry) {
      final avg = entry.value
              .map((e) => e.occasionConfidence)
              .reduce((a, b) => a + b) /
          entry.value.length;
      return OccasionSummaryModel(
        occasion: entry.key,
        matchedPhotoCount: entry.value.length,
        averageConfidence: avg,
        samplePhotoPaths: entry.value.map((e) => e.displayPath).toList(),
        topLabels: entry.value.expand((e) => e.labels).take(3).toList(),
      );
    }).toList();
  }

  @override
  Future<void> saveVideoProject(VideoProjectModel project) async {
    videos.add(project);
  }

  @override
  Future<List<VideoProjectModel>> getVideoProjects() async => videos;

  @override
  Future<void> markVideoExported(String projectId) async {}

  @override
  Future<void> deleteVideoProject(String projectId) async {
    videos.removeWhere((v) => v.id == projectId);
  }

  @override
  Future<AdminAccountModel?> verifyAdminCredentials({
    required String username,
    required String password,
  }) async {
    if (username.trim().toLowerCase() != 'admin') return null;
    final ok = await BiometricCryptoService.verifyPassword(
      password,
      _adminSalt,
      _adminHash,
    );
    if (!ok) return null;
    return AdminAccountModel(
      id: 'primary_admin',
      username: 'admin',
      mustChangePassword: _mustChangePassword,
      createdAt: DateTime(2026),
      updatedAt: DateTime.now(),
    );
  }

  @override
  Future<AdminAccountModel?> getAdminByUsername(String username) async {
    if (username.trim().toLowerCase() != 'admin') return null;
    return AdminAccountModel(
      id: 'primary_admin',
      username: 'admin',
      mustChangePassword: _mustChangePassword,
      createdAt: DateTime(2026),
      updatedAt: DateTime.now(),
    );
  }

  @override
  Future<void> changeAdminPassword({
    required String username,
    required String currentPassword,
    required String newPassword,
  }) async {
    final verified = await verifyAdminCredentials(
      username: username,
      password: currentPassword,
    );
    if (verified == null) {
      throw Exception('Current password is incorrect.');
    }
    _adminSalt = BiometricCryptoService.generateSaltBase64();
    _adminHash = await BiometricCryptoService.hashPassword(
      newPassword,
      _adminSalt,
    );
    _mustChangePassword = false;
    await logAdminActivity('Password Changed', 'Updated securely');
  }

  @override
  Future<List<AdminCategoryModel>> getCategories() async => categories;

  @override
  Future<AdminCategoryModel> saveCategory(AdminCategoryModel category) async {
    categories.removeWhere((c) => c.id == category.id);
    categories.add(category);
    await logAdminActivity('Category Saved', category.name);
    return category;
  }

  @override
  Future<void> deleteCategory(String categoryId) async {
    categories.removeWhere((c) => c.id == categoryId);
  }

  @override
  Future<List<ManagedPhotoModel>> getManagedPhotos({
    String? category,
    String? query,
  }) async {
    return managedPhotos.where((p) {
      if (category != null &&
          category.isNotEmpty &&
          category != 'All' &&
          p.categoryName != category) {
        return false;
      }
      if (query != null &&
          query.isNotEmpty &&
          !p.title.toLowerCase().contains(query.toLowerCase())) {
        return false;
      }
      return true;
    }).toList();
  }

  @override
  Future<bool> hasManagedPhotoSha(String sha256) async =>
      managedPhotos.any((p) => p.sha256 == sha256);

  @override
  Future<void> saveManagedPhoto({
    required ManagedPhotoModel managedPhoto,
    required ScannedPhotoModel indexRecord,
    required List<DetectedFaceEmbedding> faceEmbeddings,
  }) async {
    managedPhotos.add(managedPhoto);
    await saveScannedPhoto(photo: indexRecord, faceEmbeddings: faceEmbeddings);
  }

  @override
  Future<void> updateManagedPhoto(ManagedPhotoModel photo) async {
    final idx = managedPhotos.indexWhere((p) => p.id == photo.id);
    if (idx != -1) managedPhotos[idx] = photo;
  }

  @override
  Future<void> deleteManagedPhoto(String photoId) async {
    managedPhotos.removeWhere((p) => p.id == photoId);
    photos.removeWhere((p) => p.id == 'managed_$photoId');
  }

  @override
  Future<List<MusicTrackModel>> getMusicMetadata() async => musicTracks;

  @override
  Future<void> updateMusicMetadata(MusicTrackModel track) async {
    final idx = musicTracks.indexWhere((t) => t.id == track.id);
    if (idx != -1) musicTracks[idx] = track;
  }

  @override
  Future<void> logAdminActivity(String action, String details) async {
    activityLog.insert(
      0,
      AdminActivityModel(
        id: activityLog.length + 1,
        action: action,
        details: details,
        createdAt: DateTime.now(),
      ),
    );
  }

  @override
  Future<List<AdminActivityModel>> getRecentAdminActivity({
    int limit = 12,
  }) async =>
      activityLog.take(limit).toList();

  @override
  Future<Map<String, int>> getStats() async {
    return {
      'scanned': photos.length,
      'matched':
          photos.where((p) => p.isMatchedUser && !p.isRejectedMatch).length,
      'favorites': photos
          .where((p) => p.isMatchedUser && !p.isRejectedMatch && p.isFavorited)
          .length,
      'videos': videos.length,
      'managedPhotos': managedPhotos.length,
      'categories': categories.length,
      'indexedFaces': photoFaces.length,
    };
  }

  @override
  Future<void> deleteAllAppData() async {
    profile = null;
    embedding = null;
    photos.clear();
    photoFaces.clear();
    rejectedIds.clear();
    videos.clear();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
      'Welcome screen shows USER & ADMIN options; USER enters Name -> Selfie consent flow',
      (tester) async {
    final storage = _InMemoryStorageService(onboarded: false);
    final db = _FakeLocalDataStore();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storageServiceProvider.overrideWithValue(storage),
          localDbServiceProvider.overrideWithValue(db),
        ],
        child: const QuickPicApp(),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('QUICKPIC AI'), findsOneWidget);
    expect(find.text('Your Memories, Found by AI.'), findsOneWidget);
    expect(find.text('USER'), findsOneWidget);
    expect(find.text('ADMIN'), findsOneWidget);

    await tester.tap(find.text('USER'));
    await tester.pumpAndSettle();

    expect(find.text('What should we call you?'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField), 'Priya Sharma');
    await tester.tap(find.text('Continue to Selfie Setup'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Hi Priya Sharma'), findsOneWidget);
    expect(find.text('I agree to on-device recognition'), findsOneWidget);
    expect(find.text('Take Selfie / Photo'), findsOneWidget);
    expect(find.text('Choose from Gallery'), findsOneWidget);
  });

  testWidgets(
      'Admin panel blocks unauthorized routes, rejects bad password, enforces initial password change, and opens 5-tab Dashboard',
      (tester) async {
    final storage = _InMemoryStorageService(onboarded: false);
    final db = _FakeLocalDataStore();
    late ProviderContainer container;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storageServiceProvider.overrideWithValue(storage),
          localDbServiceProvider.overrideWithValue(db),
        ],
        child: Consumer(
          builder: (context, ref, _) {
            container = ProviderScope.containerOf(context);
            return const QuickPicApp();
          },
        ),
      ),
    );

    await tester.pumpAndSettle();

    // Unauthenticated route guard check
    container.read(appRouterProvider).go('/admin/dashboard');
    await tester.pumpAndSettle();
    expect(find.text('Admin Sign In'), findsOneWidget);

    // Wrong password rejected
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'admin');
    await tester.enterText(fields.at(1), 'wrong123');
    await tester.tap(find.text('Verify & Enter Admin Panel'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Invalid administrator username or password.'),
      findsOneWidget,
    );

    // Valid initial credentials (admin / bca123) require password change
    await tester.enterText(fields.at(1), 'bca123');
    await tester.tap(find.text('Verify & Enter Admin Panel'));
    await tester.pumpAndSettle();
    expect(find.text('Update Initial Password'), findsOneWidget);

    final pwFields = find.byType(TextFormField);
    await tester.enterText(pwFields.at(0), 'bca123');
    await tester.enterText(pwFields.at(1), 'StrongPass#9');
    await tester.enterText(pwFields.at(2), 'StrongPass#9');
    await tester.tap(find.text('Update Password & Unlock Dashboard'));
    await tester.pumpAndSettle();

    // Admin 5-tab Dashboard unlocked
    expect(find.textContaining('Admin Dashboard (admin)'), findsOneWidget);
    expect(find.byType(AdminBottomNav), findsOneWidget);
    expect(find.text('Managed Photos'), findsOneWidget);
    expect(find.text('Categories'), findsWidgets);

    // Check Categories tab includes Anniversary, Wedding, Birthday, Travel, Family
    await tester.tap(
      find.descendant(
        of: find.byType(AdminBottomNav),
        matching: find.text('Categories'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Birthday'), findsOneWidget);
    expect(find.text('Anniversary'), findsOneWidget);
    expect(find.text('Wedding'), findsOneWidget);

    // Admin Logout clears access cleanly
    await tester.tap(
      find.descendant(
        of: find.byType(AdminBottomNav),
        matching: find.text('Settings'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Log Out of Admin Panel'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -120));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Log Out of Admin Panel'));
    await tester.pumpAndSettle();
    expect(find.text('QUICKPIC AI'), findsOneWidget);
  });

  testWidgets(
      'Onboarded user sees 5-tab User navigation without Admin tabs, plus Insights and Privacy controls',
      (tester) async {
    final now = DateTime.now();
    final storage = _InMemoryStorageService(onboarded: true);
    final db = _FakeLocalDataStore(
      profile: UserProfileModel(
        id: 'local_owner',
        displayName: 'Alex',
        biometricConsentAccepted: true,
        biometricConsentAt: now,
        hasFaceProfile: true,
        thresholdMode: MatchThresholdMode.balanced,
        createdAt: now,
        updatedAt: now,
      ),
      initialPhotos: [
        ScannedPhotoModel(
          id: 'p1',
          filePath: '/nonexistent/anniv1.jpg',
          sha256: 'abc1',
          occasion: 'Anniversary',
          occasionConfidence: 0.90,
          labels: const ['Anniversary', 'Roses'],
          isMatchedUser: true,
          bestSimilarity: 0.78,
          takenAt: now,
          createdAt: now,
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storageServiceProvider.overrideWithValue(storage),
          localDbServiceProvider.overrideWithValue(db),
        ],
        child: const QuickPicApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Welcome back, Alex'), findsOneWidget);
    expect(find.byType(AppBottomNav), findsOneWidget);
    expect(find.byType(AdminBottomNav), findsNothing);
    expect(find.textContaining('Admin'), findsNothing);

    await tester.tap(
      find.descendant(
        of: find.byType(AppBottomNav),
        matching: find.text('AI Insights'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Detected Occasions'), findsOneWidget);
    expect(find.text('Anniversary'), findsWidgets);
    expect(find.text('Golden Years'), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byType(AppBottomNav),
        matching: find.text('Profile'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Delete Facial Profile'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Delete Facial Profile'), findsOneWidget);
    expect(find.text('Delete All Local App Data'), findsNothing);
  });
}
