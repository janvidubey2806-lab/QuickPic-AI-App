import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import '../models/admin_models.dart';
import '../models/music_recommendation_model.dart';
import '../models/occasion_summary_model.dart';
import '../models/scanned_photo_model.dart';
import '../models/user_profile_model.dart';
import '../models/video_project_model.dart';
import 'biometric_crypto_service.dart';
import 'music_catalog_service.dart';

/// Abstract local storage contract so production SQLite and unit/widget test
/// stores behave identically offline.
abstract class LocalDataStore {
  // User profile & biometrics
  Future<UserProfileModel?> getUserProfile();
  Future<UserProfileModel> upsertUserProfile(UserProfileModel profile);
  Future<void> saveFaceProfile({
    required List<double> embedding,
    String modelVersion = 'sface_2021dec',
  });
  Future<List<double>?> loadFaceProfileEmbedding();
  Future<void> deleteFacialProfile();

  // Scanned photos & face matching
  Future<bool> hasScannedAsset(String? deviceAssetId, String sha256);
  Future<bool> isRejectedPhoto(String? deviceAssetId, String sha256);
  Future<void> saveScannedPhoto({
    required ScannedPhotoModel photo,
    required List<DetectedFaceEmbedding> faceEmbeddings,
  });
  Future<List<ScannedPhotoModel>> getMatchedPhotos({
    String? occasion,
    bool favoritesOnly = false,
    bool newestFirst = true,
  });
  Future<List<ScannedPhotoModel>> getAllScannedPhotos({bool newestFirst = true});
  Future<ScannedPhotoModel?> getPhotoById(String photoId);
  Future<void> toggleFavorite(String photoId, bool isFavorited);
  Future<void> rejectMatch(String photoId);
  Future<void> updateUserOccasion(String photoId, String occasion);
  Future<int> recalculateMatches({
    required List<double> userEmbedding,
    required double threshold,
    String? referenceOccasion,
    List<String> referenceLabels = const [],
  });
  Future<List<OccasionSummaryModel>> getOccasionSummaries();

  // Video projects
  Future<void> saveVideoProject(VideoProjectModel project);
  Future<List<VideoProjectModel>> getVideoProjects();
  Future<void> markVideoExported(String projectId);
  Future<void> deleteVideoProject(String projectId);

  // Admin auth & management (strictly local & protected by PBKDF2-HMAC-SHA256)
  Future<AdminAccountModel?> verifyAdminCredentials({
    required String username,
    required String password,
  });
  Future<AdminAccountModel?> getAdminByUsername(String username);
  Future<void> changeAdminPassword({
    required String username,
    required String currentPassword,
    required String newPassword,
  });

  // Admin categories
  Future<List<AdminCategoryModel>> getCategories();
  Future<AdminCategoryModel> saveCategory(AdminCategoryModel category);
  Future<void> deleteCategory(String categoryId);

  // Admin managed photos (indexed locally into scanned_photos for AI face matching)
  Future<List<ManagedPhotoModel>> getManagedPhotos({
    String? category,
    String? query,
  });
  Future<bool> hasManagedPhotoSha(String sha256);
  Future<void> saveManagedPhoto({
    required ManagedPhotoModel managedPhoto,
    required ScannedPhotoModel indexRecord,
    required List<DetectedFaceEmbedding> faceEmbeddings,
  });
  Future<void> updateManagedPhoto(ManagedPhotoModel photo);
  Future<void> deleteManagedPhoto(String photoId);

  // Music metadata management
  Future<List<MusicTrackModel>> getMusicMetadata();
  Future<void> updateMusicMetadata(MusicTrackModel track);

  // Admin activity log
  Future<void> logAdminActivity(String action, String details);
  Future<List<AdminActivityModel>> getRecentAdminActivity({int limit = 12});

  Future<Map<String, int>> getStats();
  Future<void> deleteAllAppData();
}

/// Production SQLite implementation storing encrypted biometrics, scanned photo
/// indices, admin-managed local assets, PBKDF2 admin credentials, and videos.
class LocalDbService implements LocalDataStore {
  static const _dbName = 'quickpic_offline_v2.db';
  static const _dbVersion = 5;

  final BiometricCryptoService _crypto;
  Database? _db;

  LocalDbService(this._crypto);

  Future<Database> get database async {
    if (_db != null && _db!.isOpen) return _db!;
    final dir = await getDatabasesPath();
    final path = p.join(dir, _dbName);
    _db = await openDatabase(
      path,
      version: _dbVersion,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
    );
    return _db!;
  }

  Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS user_profile (
        id TEXT PRIMARY KEY,
        display_name TEXT NOT NULL,
        biometric_consent_accepted INTEGER NOT NULL DEFAULT 0,
        biometric_consent_at TEXT,
        selfie_path TEXT,
        has_face_profile INTEGER NOT NULL DEFAULT 0,
        threshold_mode TEXT NOT NULL DEFAULT 'balanced',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS face_profile (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        profile_id TEXT NOT NULL,
        encrypted_embedding TEXT NOT NULL,
        model_version TEXT NOT NULL DEFAULT 'sface_2021dec',
        dimensions INTEGER NOT NULL DEFAULT 128,
        created_at TEXT NOT NULL,
        FOREIGN KEY (profile_id) REFERENCES user_profile(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS scanned_photos (
        id TEXT PRIMARY KEY,
        device_asset_id TEXT UNIQUE,
        file_path TEXT NOT NULL,
        thumbnail_path TEXT,
        sha256 TEXT NOT NULL,
        width INTEGER NOT NULL DEFAULT 0,
        height INTEGER NOT NULL DEFAULT 0,
        face_count INTEGER NOT NULL DEFAULT 0,
        occasion TEXT NOT NULL DEFAULT 'General',
        occasion_confidence REAL NOT NULL DEFAULT 0.0,
        labels_json TEXT,
        user_corrected_occasion TEXT,
        is_matched_user INTEGER NOT NULL DEFAULT 0,
        best_similarity REAL,
        is_rejected_match INTEGER NOT NULL DEFAULT 0,
        is_favorited INTEGER NOT NULL DEFAULT 0,
        media_type TEXT NOT NULL DEFAULT 'photo',
        duration_ms INTEGER NOT NULL DEFAULT 0,
        clip_start_ms INTEGER,
        clip_end_ms INTEGER,
        taken_at TEXT NOT NULL,
        created_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS photo_faces (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        photo_id TEXT NOT NULL,
        face_index INTEGER NOT NULL,
        encrypted_embedding TEXT NOT NULL,
        similarity_score REAL,
        bbox_left REAL,
        bbox_top REAL,
        bbox_width REAL,
        bbox_height REAL,
        timestamp_ms INTEGER,
        FOREIGN KEY (photo_id) REFERENCES scanned_photos(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS rejected_matches (
        photo_id TEXT PRIMARY KEY,
        device_asset_id TEXT,
        sha256 TEXT NOT NULL,
        rejected_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS video_projects (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        caption TEXT NOT NULL DEFAULT '',
        date_text TEXT NOT NULL DEFAULT '',
        template TEXT NOT NULL DEFAULT 'slideshow',
        transition TEXT NOT NULL DEFAULT 'fade',
        duration_sec REAL NOT NULL DEFAULT 2.8,
        music_track_id TEXT,
        photo_paths_json TEXT NOT NULL,
        output_video_path TEXT NOT NULL,
        exported_to_gallery INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL
      )
    ''');

    await _createV3Tables(db);

    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_scanned_photos_asset ON scanned_photos(device_asset_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_scanned_photos_sha256 ON scanned_photos(sha256)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_scanned_photos_matched ON scanned_photos(is_matched_user, is_rejected_match, taken_at DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_photo_faces_photo ON photo_faces(photo_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_rejected_sha256 ON rejected_matches(sha256)',
    );
  }

  Future<void> _createV3Tables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS admin_credentials (
        id TEXT PRIMARY KEY,
        username TEXT UNIQUE NOT NULL,
        password_hash TEXT NOT NULL,
        salt TEXT NOT NULL,
        must_change_password INTEGER NOT NULL DEFAULT 1,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS admin_categories (
        id TEXT PRIMARY KEY,
        name TEXT UNIQUE NOT NULL,
        description TEXT NOT NULL DEFAULT '',
        is_default INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS managed_photos (
        id TEXT PRIMARY KEY,
        file_path TEXT NOT NULL,
        thumbnail_path TEXT,
        sha256 TEXT UNIQUE NOT NULL,
        title TEXT NOT NULL,
        description TEXT NOT NULL DEFAULT '',
        category_name TEXT NOT NULL,
        ai_occasion TEXT NOT NULL DEFAULT 'General',
        ai_confidence REAL NOT NULL DEFAULT 0.0,
        tags_json TEXT,
        face_count INTEGER NOT NULL DEFAULT 0,
        media_type TEXT NOT NULL DEFAULT 'photo',
        duration_ms INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS music_metadata (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        artist TEXT NOT NULL,
        language TEXT NOT NULL,
        mood TEXT NOT NULL,
        duration_seconds INTEGER NOT NULL,
        asset_path TEXT NOT NULL,
        occasions_csv TEXT NOT NULL,
        description TEXT NOT NULL DEFAULT ''
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS admin_activity_log (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        action TEXT NOT NULL,
        details TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL
      )
    ''');

    await _seedDefaults(db);
  }

  Future<void> _seedDefaults(Database db) async {
    final now = DateTime.now().toIso8601String();
    final existingAdmin = await db.query('admin_credentials', limit: 1);
    if (existingAdmin.isEmpty) {
      await db.insert('admin_credentials', {
        'id': 'primary_admin',
        'username': BiometricCryptoService.initialAdminUsername,
        'password_hash': BiometricCryptoService.initialAdminHashBase64,
        'salt': BiometricCryptoService.initialAdminSaltBase64,
        'must_change_password': 1,
        'created_at': now,
        'updated_at': now,
      });
    }

    const defaultCategories = [
      ('cat_birthday', 'Birthday', 'Birthday cakes, balloons & party highlights'),
      ('cat_anniversary', 'Anniversary', 'Milestone celebrations & couple moments'),
      ('cat_wedding', 'Wedding', 'Ceremonies, mandap & reception portraits'),
      ('cat_travel', 'Travel', 'Vacations, landscapes & sightseeing'),
      ('cat_family', 'Family', 'Home gatherings, kids & family portraits'),
      ('cat_celebrations', 'Other Celebrations', 'Festivals, parties & special events'),
    ];
    for (final (id, name, desc) in defaultCategories) {
      await db.insert(
        'admin_categories',
        {
          'id': id,
          'name': name,
          'description': desc,
          'is_default': 1,
          'created_at': now,
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }

    for (final track in MusicCatalogService.tracks) {
      await db.insert(
        'music_metadata',
        track.toDbMap(),
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      await _onCreate(db, newVersion);
    } else if (oldVersion < 3) {
      await _createV3Tables(db);
    }
    if (oldVersion >= 2 && oldVersion < 4) {
      try {
        await db.execute(
          "ALTER TABLE scanned_photos ADD COLUMN media_type TEXT NOT NULL DEFAULT 'photo'",
        );
      } catch (_) {}
      try {
        await db.execute(
          'ALTER TABLE scanned_photos ADD COLUMN duration_ms INTEGER NOT NULL DEFAULT 0',
        );
      } catch (_) {}
      try {
        await db.execute(
          "ALTER TABLE managed_photos ADD COLUMN media_type TEXT NOT NULL DEFAULT 'photo'",
        );
      } catch (_) {}
      try {
        await db.execute(
          'ALTER TABLE managed_photos ADD COLUMN duration_ms INTEGER NOT NULL DEFAULT 0',
        );
      } catch (_) {}
    }
    if (oldVersion >= 2 && oldVersion < 5) {
      try {
        await db.execute(
          'ALTER TABLE scanned_photos ADD COLUMN clip_start_ms INTEGER',
        );
      } catch (_) {}
      try {
        await db.execute(
          'ALTER TABLE scanned_photos ADD COLUMN clip_end_ms INTEGER',
        );
      } catch (_) {}
      try {
        await db.execute(
          'ALTER TABLE photo_faces ADD COLUMN timestamp_ms INTEGER',
        );
      } catch (_) {}
    }
  }

  @override
  Future<UserProfileModel?> getUserProfile() async {
    final db = await database;
    final rows = await db.query('user_profile', limit: 1);
    if (rows.isEmpty) return null;
    return UserProfileModel.fromDbMap(rows.first);
  }

  @override
  Future<UserProfileModel> upsertUserProfile(UserProfileModel profile) async {
    final db = await database;
    await db.insert(
      'user_profile',
      profile.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    return profile;
  }

  @override
  Future<void> saveFaceProfile({
    required List<double> embedding,
    String modelVersion = 'sface_2021dec',
  }) async {
    final db = await database;
    final encrypted = await _crypto.encryptEmbedding(embedding);
    final now = DateTime.now().toIso8601String();
    await db.transaction((txn) async {
      await txn.delete(
        'face_profile',
        where: 'profile_id = ?',
        whereArgs: ['local_owner'],
      );
      await txn.insert('face_profile', {
        'profile_id': 'local_owner',
        'encrypted_embedding': encrypted,
        'model_version': modelVersion,
        'dimensions': embedding.length,
        'created_at': now,
      });
      await txn.update(
        'user_profile',
        {'has_face_profile': 1, 'updated_at': now},
        where: 'id = ?',
        whereArgs: ['local_owner'],
      );
    });
  }

  @override
  Future<List<double>?> loadFaceProfileEmbedding() async {
    final db = await database;
    final rows = await db.query(
      'face_profile',
      where: 'profile_id = ?',
      whereArgs: ['local_owner'],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final encrypted = rows.first['encrypted_embedding']?.toString();
    if (encrypted == null || encrypted.isEmpty) return null;
    return _crypto.decryptEmbedding(encrypted);
  }

  @override
  Future<void> deleteFacialProfile() async {
    final db = await database;
    final profile = await getUserProfile();
    if (profile?.selfiePath != null) {
      final f = File(profile!.selfiePath!);
      if (f.existsSync()) {
        try {
          await f.delete();
        } catch (_) {}
      }
    }
    final now = DateTime.now().toIso8601String();
    await db.transaction((txn) async {
      await txn.delete('face_profile');
      await txn.update(
        'user_profile',
        {
          'has_face_profile': 0,
          'selfie_path': null,
          'biometric_consent_accepted': 0,
          'biometric_consent_at': null,
          'updated_at': now,
        },
        where: 'id = ?',
        whereArgs: ['local_owner'],
      );
      await txn.update('scanned_photos', {
        'is_matched_user': 0,
        'best_similarity': null,
      });
      await txn.update('photo_faces', {'similarity_score': null});
    });
  }

  @override
  Future<bool> hasScannedAsset(String? deviceAssetId, String sha256) async {
    final db = await database;
    if (deviceAssetId != null && deviceAssetId.isNotEmpty) {
      final rows = await db.query(
        'scanned_photos',
        columns: ['id'],
        where: 'device_asset_id = ? OR sha256 = ?',
        whereArgs: [deviceAssetId, sha256],
        limit: 1,
      );
      return rows.isNotEmpty;
    }
    final rows = await db.query(
      'scanned_photos',
      columns: ['id'],
      where: 'sha256 = ?',
      whereArgs: [sha256],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  @override
  Future<bool> isRejectedPhoto(String? deviceAssetId, String sha256) async {
    final db = await database;
    final rows = await db.query(
      'rejected_matches',
      columns: ['photo_id'],
      where: deviceAssetId != null && deviceAssetId.isNotEmpty
          ? 'device_asset_id = ? OR sha256 = ?'
          : 'sha256 = ?',
      whereArgs: deviceAssetId != null && deviceAssetId.isNotEmpty
          ? [deviceAssetId, sha256]
          : [sha256],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  @override
  Future<void> saveScannedPhoto({
    required ScannedPhotoModel photo,
    required List<DetectedFaceEmbedding> faceEmbeddings,
  }) async {
    final db = await database;
    final encryptedFaces = <Map<String, dynamic>>[];
    for (final f in faceEmbeddings) {
      final enc = await _crypto.encryptEmbedding(f.embedding);
      encryptedFaces.add({
        'photo_id': photo.id,
        'face_index': f.faceIndex,
        'encrypted_embedding': enc,
        'similarity_score': f.similarityScore,
        'bbox_left': f.left,
        'bbox_top': f.top,
        'bbox_width': f.width,
        'bbox_height': f.height,
        'timestamp_ms': f.timestampMs,
      });
    }

    await db.transaction((txn) async {
      await txn.insert(
        'scanned_photos',
        photo.toDbMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await txn.delete('photo_faces', where: 'photo_id = ?', whereArgs: [photo.id]);
      for (final row in encryptedFaces) {
        await txn.insert('photo_faces', row);
      }
    });
  }

  @override
  Future<List<ScannedPhotoModel>> getMatchedPhotos({
    String? occasion,
    bool favoritesOnly = false,
    bool newestFirst = true,
  }) async {
    final db = await database;
    final whereParts = <String>['is_matched_user = 1', 'is_rejected_match = 0'];
    final args = <Object?>[];
    if (favoritesOnly) {
      whereParts.add('is_favorited = 1');
    }
    if (occasion != null && occasion.isNotEmpty && occasion != 'All') {
      if (occasion == 'Videos') {
        whereParts.add("media_type = 'video'");
      } else {
        whereParts.add('COALESCE(user_corrected_occasion, occasion) = ?');
        args.add(occasion);
      }
    }

    final rows = await db.query(
      'scanned_photos',
      where: whereParts.join(' AND '),
      whereArgs: args,
      orderBy: 'taken_at ${newestFirst ? 'DESC' : 'ASC'}',
    );
    return rows.map(ScannedPhotoModel.fromDbMap).toList();
  }

  @override
  Future<List<ScannedPhotoModel>> getAllScannedPhotos({
    bool newestFirst = true,
  }) async {
    final db = await database;
    final rows = await db.query(
      'scanned_photos',
      orderBy: 'taken_at ${newestFirst ? 'DESC' : 'ASC'}',
    );
    return rows.map(ScannedPhotoModel.fromDbMap).toList();
  }

  @override
  Future<ScannedPhotoModel?> getPhotoById(String photoId) async {
    final db = await database;
    final rows = await db.query(
      'scanned_photos',
      where: 'id = ?',
      whereArgs: [photoId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return ScannedPhotoModel.fromDbMap(rows.first);
  }

  @override
  Future<void> toggleFavorite(String photoId, bool isFavorited) async {
    final db = await database;
    await db.update(
      'scanned_photos',
      {'is_favorited': isFavorited ? 1 : 0},
      where: 'id = ?',
      whereArgs: [photoId],
    );
  }

  @override
  Future<void> rejectMatch(String photoId) async {
    final db = await database;
    final photo = await getPhotoById(photoId);
    final now = DateTime.now().toIso8601String();
    await db.transaction((txn) async {
      await txn.update(
        'scanned_photos',
        {'is_rejected_match': 1, 'is_matched_user': 0},
        where: 'id = ?',
        whereArgs: [photoId],
      );
      if (photo != null) {
        await txn.insert(
          'rejected_matches',
          {
            'photo_id': photo.id,
            'device_asset_id': photo.deviceAssetId,
            'sha256': photo.sha256,
            'rejected_at': now,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
  }

  @override
  Future<void> updateUserOccasion(String photoId, String occasion) async {
    final db = await database;
    await db.update(
      'scanned_photos',
      {'user_corrected_occasion': occasion},
      where: 'id = ?',
      whereArgs: [photoId],
    );
  }

  @override
  Future<int> recalculateMatches({
    required List<double> userEmbedding,
    required double threshold,
    String? referenceOccasion,
    List<String> referenceLabels = const [],
  }) async {
    final db = await database;
    final photos = await getAllScannedPhotos();
    final faceRows = await db.query('photo_faces');
    final facesByPhoto = <String, List<Map<String, dynamic>>>{};
    for (final row in faceRows) {
      final pid = row['photo_id'].toString();
      facesByPhoto.putIfAbsent(pid, () => []).add(row);
    }

    int matchedCount = 0;
    final hasFaceEmbedding = userEmbedding.isNotEmpty;
    final normalizedUser =
        hasFaceEmbedding ? BiometricCryptoService.normalize(userEmbedding) : <double>[];
    final refLabelsLower =
        referenceLabels.map((e) => e.toLowerCase()).toSet();

    await db.transaction((txn) async {
      for (final photo in photos) {
        if (photo.isRejectedMatch) {
          await txn.update(
            'scanned_photos',
            {'is_matched_user': 0},
            where: 'id = ?',
            whereArgs: [photo.id],
          );
          continue;
        }

        double? best;
        int? minMatchedTs;
        int? maxMatchedTs;
        if (hasFaceEmbedding) {
          final faces = facesByPhoto[photo.id] ?? const [];
          for (final face in faces) {
            final enc = face['encrypted_embedding']?.toString();
            if (enc == null || enc.isEmpty) continue;
            final emb = await _crypto.decryptEmbedding(enc);
            final score =
                BiometricCryptoService.cosineSimilarity(normalizedUser, emb);
            await txn.update(
              'photo_faces',
              {'similarity_score': score},
              where: 'id = ?',
              whereArgs: [face['id']],
            );
            if (best == null || score > best) best = score;
            if (score >= threshold && face['timestamp_ms'] != null) {
              final ts = (face['timestamp_ms'] as num).toInt();
              if (minMatchedTs == null || ts < minMatchedTs) {
                minMatchedTs = ts;
              }
              if (maxMatchedTs == null || ts > maxMatchedTs) {
                maxMatchedTs = ts;
              }
            }
          }
        }

        bool matched = hasFaceEmbedding && best != null && best >= threshold;
        // Only fall back to occasion/scene matching when user has NO face profile
        // (i.e. non-face reference photo). When a face selfie is registered, ONLY
        // photos containing the user's matched face are shown.
        if (!matched && !hasFaceEmbedding) {
          if (referenceOccasion != null &&
              referenceOccasion != 'General' &&
              photo.effectiveOccasion == referenceOccasion) {
            matched = true;
          } else if (refLabelsLower.isNotEmpty) {
            matched = photo.labels
                .any((l) => refLabelsLower.contains(l.toLowerCase()));
          }
        }

        int? clipStart;
        int? clipEnd;
        if (matched &&
            photo.isVideo &&
            minMatchedTs != null &&
            maxMatchedTs != null) {
          final maxDur = photo.durationMs > 0 ? photo.durationMs : maxMatchedTs + 2000;
          clipStart = (minMatchedTs - 1000).clamp(0, maxDur);
          clipEnd = (maxMatchedTs + 1500).clamp(clipStart + 1000, maxDur);
          if (clipEnd <= clipStart) {
            clipEnd = clipStart + 2000;
          }
        }

        if (matched) matchedCount++;
        await txn.update(
          'scanned_photos',
          {
            'is_matched_user': matched ? 1 : 0,
            'best_similarity': best,
            'clip_start_ms': clipStart,
            'clip_end_ms': clipEnd,
          },
          where: 'id = ?',
          whereArgs: [photo.id],
        );
      }
    });

    return matchedCount;
  }

  @override
  Future<List<OccasionSummaryModel>> getOccasionSummaries() async {
    final matched = await getMatchedPhotos();
    final grouped = <String, List<ScannedPhotoModel>>{};
    for (final pItem in matched) {
      grouped.putIfAbsent(pItem.effectiveOccasion, () => []).add(pItem);
    }

    final summaries = <OccasionSummaryModel>[];
    grouped.forEach((occasion, items) {
      final avgConf = items.isEmpty
          ? 0.0
          : items.map((e) => e.occasionConfidence).reduce((a, b) => a + b) /
              items.length;
      final labelCounts = <String, int>{};
      for (final item in items) {
        for (final lbl in item.labels) {
          labelCounts[lbl] = (labelCounts[lbl] ?? 0) + 1;
        }
      }
      final topLabels = labelCounts.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      summaries.add(
        OccasionSummaryModel(
          occasion: occasion,
          matchedPhotoCount: items.length,
          averageConfidence: avgConf,
          samplePhotoPaths: items.take(4).map((e) => e.displayPath).toList(),
          topLabels: topLabels.take(4).map((e) => e.key).toList(),
        ),
      );
    });

    summaries.sort((a, b) => b.matchedPhotoCount.compareTo(a.matchedPhotoCount));
    return summaries;
  }

  @override
  Future<void> saveVideoProject(VideoProjectModel project) async {
    final db = await database;
    await db.insert(
      'video_projects',
      project.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<List<VideoProjectModel>> getVideoProjects() async {
    final db = await database;
    final rows = await db.query('video_projects', orderBy: 'created_at DESC');
    return rows.map(VideoProjectModel.fromDbMap).toList();
  }

  @override
  Future<void> markVideoExported(String projectId) async {
    final db = await database;
    await db.update(
      'video_projects',
      {'exported_to_gallery': 1},
      where: 'id = ?',
      whereArgs: [projectId],
    );
  }

  @override
  Future<void> deleteVideoProject(String projectId) async {
    final db = await database;
    final rows = await db.query(
      'video_projects',
      where: 'id = ?',
      whereArgs: [projectId],
      limit: 1,
    );
    if (rows.isNotEmpty) {
      final path = rows.first['output_video_path']?.toString();
      if (path != null && path.isNotEmpty) {
        final file = File(path);
        if (file.existsSync()) {
          try {
            await file.delete();
          } catch (_) {}
        }
      }
    }
    await db.delete('video_projects', where: 'id = ?', whereArgs: [projectId]);
  }

  @override
  Future<AdminAccountModel?> verifyAdminCredentials({
    required String username,
    required String password,
  }) async {
    final db = await database;
    final rows = await db.query(
      'admin_credentials',
      where: 'LOWER(username) = ?',
      whereArgs: [username.trim().toLowerCase()],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final row = rows.first;
    final ok = await BiometricCryptoService.verifyPassword(
      password,
      row['salt'].toString(),
      row['password_hash'].toString(),
    );
    if (!ok) return null;
    return AdminAccountModel.fromDbMap(row);
  }

  @override
  Future<AdminAccountModel?> getAdminByUsername(String username) async {
    final db = await database;
    final rows = await db.query(
      'admin_credentials',
      where: 'LOWER(username) = ?',
      whereArgs: [username.trim().toLowerCase()],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return AdminAccountModel.fromDbMap(rows.first);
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
    if (newPassword.trim().length < 6) {
      throw Exception('New password must be at least 6 characters.');
    }
    if (newPassword == currentPassword) {
      throw Exception('New password must be different from current password.');
    }

    final db = await database;
    final newSalt = BiometricCryptoService.generateSaltBase64();
    final newHash = await BiometricCryptoService.hashPassword(newPassword, newSalt);
    final now = DateTime.now().toIso8601String();
    await db.update(
      'admin_credentials',
      {
        'salt': newSalt,
        'password_hash': newHash,
        'must_change_password': 0,
        'updated_at': now,
      },
      where: 'id = ?',
      whereArgs: [verified.id],
    );
    await logAdminActivity('Password Changed', 'Admin credentials updated securely.');
  }

  @override
  Future<List<AdminCategoryModel>> getCategories() async {
    final db = await database;
    final cats = await db.query('admin_categories', orderBy: 'is_default DESC, name ASC');
    final counts = await db.rawQuery(
      'SELECT category_name, COUNT(*) as cnt FROM managed_photos GROUP BY category_name',
    );
    final countMap = <String, int>{};
    for (final row in counts) {
      countMap[row['category_name'].toString()] = row['cnt'] as int? ?? 0;
    }
    return cats
        .map(
          (row) => AdminCategoryModel.fromDbMap(
            row,
            photoCount: countMap[row['name'].toString()] ?? 0,
          ),
        )
        .toList();
  }

  @override
  Future<AdminCategoryModel> saveCategory(AdminCategoryModel category) async {
    final db = await database;
    await db.insert(
      'admin_categories',
      category.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    await logAdminActivity('Category Saved', category.name);
    return category;
  }

  @override
  Future<void> deleteCategory(String categoryId) async {
    final db = await database;
    final rows = await db.query(
      'admin_categories',
      where: 'id = ?',
      whereArgs: [categoryId],
      limit: 1,
    );
    if (rows.isEmpty) return;
    final catName = rows.first['name'].toString();
    await db.transaction((txn) async {
      await txn.update(
        'managed_photos',
        {'category_name': 'Other Celebrations'},
        where: 'category_name = ?',
        whereArgs: [catName],
      );
      await txn.delete('admin_categories', where: 'id = ?', whereArgs: [categoryId]);
    });
    await logAdminActivity('Category Removed', catName);
  }

  @override
  Future<List<ManagedPhotoModel>> getManagedPhotos({
    String? category,
    String? query,
  }) async {
    final db = await database;
    final whereParts = <String>[];
    final args = <Object?>[];
    if (category != null && category.isNotEmpty && category != 'All') {
      whereParts.add('category_name = ?');
      args.add(category);
    }
    if (query != null && query.trim().isNotEmpty) {
      final like = '%${query.trim()}%';
      whereParts.add('(title LIKE ? OR description LIKE ? OR category_name LIKE ?)');
      args.addAll([like, like, like]);
    }
    final rows = await db.query(
      'managed_photos',
      where: whereParts.isEmpty ? null : whereParts.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'created_at DESC',
    );
    return rows.map(ManagedPhotoModel.fromDbMap).toList();
  }

  @override
  Future<bool> hasManagedPhotoSha(String sha256) async {
    final db = await database;
    final rows = await db.query(
      'managed_photos',
      columns: ['id'],
      where: 'sha256 = ?',
      whereArgs: [sha256],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  @override
  Future<void> saveManagedPhoto({
    required ManagedPhotoModel managedPhoto,
    required ScannedPhotoModel indexRecord,
    required List<DetectedFaceEmbedding> faceEmbeddings,
  }) async {
    final db = await database;
    final encryptedFaces = <Map<String, dynamic>>[];
    for (final f in faceEmbeddings) {
      final enc = await _crypto.encryptEmbedding(f.embedding);
      encryptedFaces.add({
        'photo_id': indexRecord.id,
        'face_index': f.faceIndex,
        'encrypted_embedding': enc,
        'similarity_score': f.similarityScore,
        'bbox_left': f.left,
        'bbox_top': f.top,
        'bbox_width': f.width,
        'bbox_height': f.height,
        'timestamp_ms': f.timestampMs,
      });
    }

    await db.transaction((txn) async {
      await txn.insert(
        'managed_photos',
        managedPhoto.toDbMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await txn.insert(
        'scanned_photos',
        indexRecord.toDbMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await txn.delete('photo_faces', where: 'photo_id = ?', whereArgs: [indexRecord.id]);
      for (final row in encryptedFaces) {
        await txn.insert('photo_faces', row);
      }
    });
    await logAdminActivity(
      'Photo Added',
      '${managedPhoto.title} (${managedPhoto.categoryName})',
    );
  }

  @override
  Future<void> updateManagedPhoto(ManagedPhotoModel photo) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.update(
        'managed_photos',
        {
          'title': photo.title,
          'description': photo.description,
          'category_name': photo.categoryName,
        },
        where: 'id = ?',
        whereArgs: [photo.id],
      );
      await txn.update(
        'scanned_photos',
        {'user_corrected_occasion': photo.categoryName},
        where: 'id = ?',
        whereArgs: ['managed_${photo.id}'],
      );
    });
    await logAdminActivity('Photo Updated', '${photo.title} → ${photo.categoryName}');
  }

  @override
  Future<void> deleteManagedPhoto(String photoId) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('managed_photos', where: 'id = ?', whereArgs: [photoId]);
      await txn.delete(
        'scanned_photos',
        where: 'id = ?',
        whereArgs: ['managed_$photoId'],
      );
    });
    await logAdminActivity('Photo Deleted', photoId);
  }

  @override
  Future<List<MusicTrackModel>> getMusicMetadata() async {
    final db = await database;
    final rows = await db.query('music_metadata');
    if (rows.isEmpty) return List<MusicTrackModel>.from(MusicCatalogService.tracks);
    return rows.map(MusicTrackModel.fromDbMap).toList();
  }

  @override
  Future<void> updateMusicMetadata(MusicTrackModel track) async {
    final db = await database;
    await db.insert(
      'music_metadata',
      track.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    await logAdminActivity('Music Metadata Updated', '${track.title} (${track.language})');
  }

  @override
  Future<void> logAdminActivity(String action, String details) async {
    final db = await database;
    await db.insert('admin_activity_log', {
      'action': action,
      'details': details,
      'created_at': DateTime.now().toIso8601String(),
    });
  }

  @override
  Future<List<AdminActivityModel>> getRecentAdminActivity({int limit = 12}) async {
    final db = await database;
    final rows = await db.query(
      'admin_activity_log',
      orderBy: 'id DESC',
      limit: limit,
    );
    return rows.map(AdminActivityModel.fromDbMap).toList();
  }

  @override
  Future<Map<String, int>> getStats() async {
    final db = await database;
    final totalScanned = Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM scanned_photos'),
        ) ??
        0;
    final matched = Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COUNT(*) FROM scanned_photos WHERE is_matched_user = 1 AND is_rejected_match = 0',
          ),
        ) ??
        0;
    final favorites = Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COUNT(*) FROM scanned_photos WHERE is_matched_user = 1 AND is_rejected_match = 0 AND is_favorited = 1',
          ),
        ) ??
        0;
    final videos = Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM video_projects'),
        ) ??
        0;
    final managedPhotos = Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM managed_photos'),
        ) ??
        0;
    final categories = Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM admin_categories'),
        ) ??
        0;
    final indexedFaces = Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM photo_faces'),
        ) ??
        0;
    return {
      'scanned': totalScanned,
      'matched': matched,
      'favorites': favorites,
      'videos': videos,
      'managedPhotos': managedPhotos,
      'categories': categories,
      'indexedFaces': indexedFaces,
    };
  }

  @override
  Future<void> deleteAllAppData() async {
    final db = await database;
    final videos = await getVideoProjects();
    for (final v in videos) {
      final f = File(v.outputVideoPath);
      if (f.existsSync()) {
        try {
          await f.delete();
        } catch (_) {}
      }
    }
    final photos = await getAllScannedPhotos();
    for (final photo in photos) {
      if (photo.thumbnailPath != null && photo.thumbnailPath!.isNotEmpty) {
        final thumb = File(photo.thumbnailPath!);
        if (thumb.existsSync()) {
          try {
            await thumb.delete();
          } catch (_) {}
        }
      }
    }
    final profile = await getUserProfile();
    if (profile?.selfiePath != null) {
      final selfie = File(profile!.selfiePath!);
      if (selfie.existsSync()) {
        try {
          await selfie.delete();
        } catch (_) {}
      }
    }

    await db.transaction((txn) async {
      await txn.delete('photo_faces');
      await txn.delete('face_profile');
      await txn.delete('rejected_matches');
      await txn.delete('video_projects');
      await txn.delete('scanned_photos');
      await txn.delete('user_profile');
    });
    await _crypto.clearKey(wipePersisted: true);
  }
}
