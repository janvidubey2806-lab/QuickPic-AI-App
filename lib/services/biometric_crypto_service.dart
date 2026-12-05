import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import 'storage_service.dart';

/// Encrypts and decrypts facial embeddings using AES-256-GCM with a key stored
/// in Android Keystore via [StorageService], performs PBKDF2-HMAC-SHA256 admin
/// password hashing/verification, and computes L2-normalized cosine similarity.
class BiometricCryptoService {
  static const int _nonceLength = 12;
  static const int _macLength = 16;

  /// Salted PBKDF2-HMAC-SHA256 (50,000 iterations) digest of the initial setup password,
  /// avoiding any plaintext credential string in application source code.
  static const String initialAdminUsername = 'admin';
  static const String initialAdminSaltBase64 = 'irInSaVUE96Zo25qgsC+mA==';
  static const String initialAdminHashBase64 =
      'iUS2bedacDkl2NsaBivqNCdGRSV4cyaV/bw+hrorfj8=';

  static final Pbkdf2 _pbkdf2 = Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: 50000,
    bits: 256,
  );

  final StorageService? storage;
  final AesGcm _aesGcm = AesGcm.with256bits();
  SecretKey? _cachedKey;

  BiometricCryptoService({this.storage, SecretKey? overrideKey})
      : _cachedKey = overrideKey;

  static String generateSaltBase64([int length = 16]) {
    final rng = math.Random.secure();
    final bytes = Uint8List.fromList(
      List<int>.generate(length, (_) => rng.nextInt(256)),
    );
    return base64Encode(bytes);
  }

  static String generateSessionToken() {
    final rng = math.Random.secure();
    final bytes = Uint8List.fromList(
      List<int>.generate(32, (_) => rng.nextInt(256)),
    );
    return base64UrlEncode(bytes);
  }

  static Future<String> hashPassword(String password, String saltBase64) async {
    final salt = base64Decode(saltBase64);
    final secretKey = await _pbkdf2.deriveKeyFromPassword(
      password: password,
      nonce: salt,
    );
    final bytes = await secretKey.extractBytes();
    return base64Encode(bytes);
  }

  static Future<bool> verifyPassword(
    String password,
    String saltBase64,
    String expectedHashBase64,
  ) async {
    final candidateHash = await hashPassword(password, saltBase64);
    final a = base64Decode(candidateHash);
    final b = base64Decode(expectedHashBase64);
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  Future<SecretKey> _getOrCreateKey() async {
    if (_cachedKey != null) return _cachedKey!;

    final localStorage = storage;
    if (localStorage != null) {
      final existing = await localStorage.getBiometricMasterKeyBase64();
      if (existing != null && existing.isNotEmpty) {
        final raw = base64Decode(existing);
        if (raw.length == 32) {
          _cachedKey = SecretKey(raw);
          return _cachedKey!;
        }
      }
      final newKey = await _aesGcm.newSecretKey();
      final bytes = await newKey.extractBytes();
      await localStorage.saveBiometricMasterKeyBase64(base64Encode(bytes));
      _cachedKey = SecretKey(bytes);
      return _cachedKey!;
    }

    final fallbackKey = await _aesGcm.newSecretKey();
    _cachedKey = fallbackKey;
    return fallbackKey;
  }

  /// Drops cached key in memory and optionally wipes persisted key material.
  Future<void> clearKey({bool wipePersisted = false}) async {
    _cachedKey = null;
    if (wipePersisted && storage != null) {
      await storage!.deleteBiometricMasterKey();
    }
  }

  /// Encodes [embedding] into binary float64 bytes and encrypts with AES-256-GCM.
  Future<String> encryptEmbedding(List<double> embedding) async {
    final key = await _getOrCreateKey();
    final floatList = Float64List.fromList(embedding);
    final clearBytes = floatList.buffer.asUint8List();
    final box = await _aesGcm.encrypt(clearBytes, secretKey: key);
    return base64Encode(box.concatenation());
  }

  /// Decrypts base64 AES-256-GCM payload back into a normalized embedding vector.
  Future<List<double>> decryptEmbedding(String encryptedBase64) async {
    final key = await _getOrCreateKey();
    final raw = base64Decode(encryptedBase64);
    final box = SecretBox.fromConcatenation(
      raw,
      nonceLength: _nonceLength,
      macLength: _macLength,
    );
    final clearBytes = await _aesGcm.decrypt(box, secretKey: key);
    final buffer = Uint8List.fromList(clearBytes).buffer;
    final floats = Float64List.view(buffer);
    return List<double>.from(floats);
  }

  /// L2-normalizes a vector so cosine similarity reduces to dot product.
  static List<double> normalize(List<double> vector) {
    if (vector.isEmpty) return const [];
    double sumSq = 0;
    for (final v in vector) {
      sumSq += v * v;
    }
    final norm = math.sqrt(sumSq);
    if (norm <= 1e-12) return List<double>.filled(vector.length, 0);
    return vector.map((v) => v / norm).toList(growable: false);
  }

  /// Computes cosine similarity in [-1.0, 1.0] between two vectors.
  static double cosineSimilarity(List<double> a, List<double> b) {
    if (a.isEmpty || b.isEmpty || a.length != b.length) return -1.0;
    double dot = 0;
    double normA = 0;
    double normB = 0;
    for (var i = 0; i < a.length; i++) {
      final va = a[i];
      final vb = b[i];
      dot += va * vb;
      normA += va * va;
      normB += vb * vb;
    }
    final denom = math.sqrt(normA) * math.sqrt(normB);
    if (denom <= 1e-12) return -1.0;
    return (dot / denom).clamp(-1.0, 1.0);
  }
}
