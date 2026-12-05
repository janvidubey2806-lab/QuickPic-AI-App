import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart' show sha256;
import 'package:cryptography/cryptography.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'biometric_crypto_service.dart';
import 'local_db_service.dart';

/// Encrypted local backup & restore for QuickPic AI.
/// Exports Admin albums, managed media metadata, scanned indices, and profile
/// encrypted with a user-chosen passphrase (AES-256-GCM + PBKDF2-HMAC-SHA256)
/// so backups can be safely validated and restored even on another device.
class BackupService {
  static final Pbkdf2 _kdf = Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: 25000,
    bits: 256,
  );
  static final AesGcm _aes = AesGcm.with256bits();

  final LocalDbService _db;

  BackupService(this._db);

  Future<File> exportEncryptedBackup(String passphrase) async {
    if (passphrase.trim().length < 4) {
      throw Exception('Backup passphrase must be at least 4 characters.');
    }
    final db = await _db.database;
    final categories = await db.query('admin_categories');
    final managed = await db.query('managed_photos');
    final scanned = await db.query('scanned_photos');
    final profiles = await db.query('user_profile');

    final plainJson = jsonEncode({
      'admin_categories': categories,
      'managed_photos': managed,
      'scanned_photos': scanned,
      'user_profile': profiles,
    });

    final saltB64 = BiometricCryptoService.generateSaltBase64(16);
    final salt = base64Decode(saltB64);
    final key = await _kdf.deriveKeyFromPassword(
      password: passphrase,
      nonce: salt,
    );

    final clearBytes = utf8.encode(plainJson);
    final checksum = sha256.convert(clearBytes).toString();
    final box = await _aes.encrypt(clearBytes, secretKey: key);

    final envelope = jsonEncode({
      'app': 'QuickPicAI',
      'version': 1,
      'exportedAt': DateTime.now().toIso8601String(),
      'salt': saltB64,
      'checksum': checksum,
      'payload': base64Encode(box.concatenation()),
    });

    final docs = await getApplicationDocumentsDirectory();
    final backupDir = Directory(p.join(docs.path, 'backups'));
    if (!backupDir.existsSync()) backupDir.createSync(recursive: true);

    final ts = DateTime.now().millisecondsSinceEpoch;
    final outFile = File(p.join(backupDir.path, 'QuickPic_Backup_$ts.qpbackup'));
    await outFile.writeAsString(envelope, flush: true);
    await _db.logAdminActivity('Backup Exported', p.basename(outFile.path));
    return outFile;
  }

  Future<({int categories, int mediaItems})> restoreEncryptedBackup(
    String filePath,
    String passphrase,
  ) async {
    final file = File(filePath);
    if (!file.existsSync()) {
      throw Exception('Backup file not found.');
    }
    final raw = await file.readAsString();
    final Map<String, dynamic> envelope;
    try {
      envelope = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      throw Exception('Invalid backup file format.');
    }
    if (envelope['app'] != 'QuickPicAI') {
      throw Exception('Not a valid QuickPic AI backup file.');
    }

    final saltB64 = envelope['salt']?.toString() ?? '';
    final payloadB64 = envelope['payload']?.toString() ?? '';
    final expectedChecksum = envelope['checksum']?.toString() ?? '';
    if (saltB64.isEmpty || payloadB64.isEmpty || expectedChecksum.isEmpty) {
      throw Exception('Corrupted backup header.');
    }

    final salt = base64Decode(saltB64);
    final key = await _kdf.deriveKeyFromPassword(
      password: passphrase,
      nonce: salt,
    );
    final box = SecretBox.fromConcatenation(
      base64Decode(payloadB64),
      nonceLength: 12,
      macLength: 16,
    );

    final List<int> clearBytes;
    try {
      clearBytes = await _aes.decrypt(box, secretKey: key);
    } catch (_) {
      throw Exception('Incorrect backup passphrase or corrupted backup.');
    }

    final actualChecksum = sha256.convert(clearBytes).toString();
    if (actualChecksum != expectedChecksum) {
      throw Exception('Backup integrity check failed (checksum mismatch).');
    }

    final data = jsonDecode(utf8.decode(clearBytes)) as Map<String, dynamic>;
    final categories =
        (data['admin_categories'] as List<dynamic>? ?? const [])
            .cast<Map<String, dynamic>>();
    final managed = (data['managed_photos'] as List<dynamic>? ?? const [])
        .cast<Map<String, dynamic>>();
    final scanned = (data['scanned_photos'] as List<dynamic>? ?? const [])
        .cast<Map<String, dynamic>>();

    final db = await _db.database;
    await db.transaction((txn) async {
      for (final c in categories) {
        await txn.insert(
          'admin_categories',
          c,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      for (final m in managed) {
        await txn.insert(
          'managed_photos',
          m,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      for (final s in scanned) {
        await txn.insert(
          'scanned_photos',
          s,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });

    await _db.logAdminActivity(
      'Backup Restored',
      '${categories.length} albums, ${managed.length} media items',
    );
    return (categories: categories.length, mediaItems: managed.length);
  }
}
