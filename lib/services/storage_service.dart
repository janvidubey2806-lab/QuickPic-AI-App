import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Local-only secure key and preference storage backed by Android Keystore
/// (via EncryptedSharedPreferences) and SharedPreferences.
class StorageService {
  static const _themeKey = 'qp_theme_mode';
  static const _biometricKeyKey = 'qp_biometric_aes256_key';
  static const _onboardingCompletedKey = 'qp_onboarding_completed';
  static const _scanCompletedOnceKey = 'qp_scan_completed_once';
  static const _adminSessionUsernameKey = 'qp_admin_session_username';
  static const _adminSessionTokenKey = 'qp_admin_session_token';
  static const _recognizedOccasionKey = 'qp_recognized_occasion';
  static const _recognizedLabelsKey = 'qp_recognized_labels';
  static const _faceRecEnabledKey = 'qp_face_rec_enabled';

  final FlutterSecureStorage _secure = const FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  Future<String?> getBiometricMasterKeyBase64() async {
    try {
      return await _secure.read(key: _biometricKeyKey);
    } catch (_) {
      await _secure.deleteAll();
      return null;
    }
  }

  Future<void> saveBiometricMasterKeyBase64(String base64Key) async {
    try {
      await _secure.write(key: _biometricKeyKey, value: base64Key);
    } catch (_) {
      await _secure.deleteAll();
      await _secure.write(key: _biometricKeyKey, value: base64Key);
    }
  }

  Future<void> deleteBiometricMasterKey() async {
    try {
      await _secure.delete(key: _biometricKeyKey);
    } catch (_) {}
  }

  Future<void> saveAdminSession({
    required String username,
    required String token,
  }) async {
    try {
      await _secure.write(key: _adminSessionUsernameKey, value: username);
      await _secure.write(key: _adminSessionTokenKey, value: token);
    } catch (_) {
      await _secure.deleteAll();
      await _secure.write(key: _adminSessionUsernameKey, value: username);
      await _secure.write(key: _adminSessionTokenKey, value: token);
    }
  }

  Future<String?> getAdminSessionUsername() async {
    try {
      final token = await _secure.read(key: _adminSessionTokenKey);
      if (token == null || token.isEmpty) return null;
      return await _secure.read(key: _adminSessionUsernameKey);
    } catch (_) {
      await _secure.deleteAll();
      return null;
    }
  }

  Future<void> clearAdminSession() async {
    await _secure.delete(key: _adminSessionUsernameKey);
    await _secure.delete(key: _adminSessionTokenKey);
  }

  Future<void> setThemeMode(String mode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_themeKey, mode);
  }

  Future<String?> getThemeMode() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_themeKey);
  }

  Future<void> setOnboardingCompleted(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_onboardingCompletedKey, value);
  }

  Future<bool> isOnboardingCompleted() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_onboardingCompletedKey) ?? false;
  }

  Future<void> setScanCompletedOnce(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_scanCompletedOnceKey, value);
  }

  Future<bool> isScanCompletedOnce() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_scanCompletedOnceKey) ?? false;
  }

  Future<void> saveRecognizedReference({
    required String occasion,
    required List<String> labels,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_recognizedOccasionKey, occasion);
    await prefs.setStringList(_recognizedLabelsKey, labels);
  }

  Future<String?> getRecognizedOccasion() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_recognizedOccasionKey);
  }

  Future<List<String>> getRecognizedLabels() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_recognizedLabelsKey) ?? const [];
  }

  Future<bool> isFacialRecognitionEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_faceRecEnabledKey) ?? true;
  }

  Future<void> setFacialRecognitionEnabled(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_faceRecEnabledKey, value);
  }

  Future<void> clearAll() async {
    await _secure.deleteAll();
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
  }
}
