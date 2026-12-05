import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../services/biometric_crypto_service.dart';
import '../services/cloud_sync_service.dart';
import '../services/local_db_service.dart';
import '../services/music_catalog_service.dart';
import '../services/on_device_ai_service.dart';
import '../services/photo_scanner_service.dart';
import '../services/storage_service.dart';
import '../services/video_creator_service.dart';
import '../services/youtube_music_service.dart';

final storageServiceProvider = Provider<StorageService>((ref) {
  return StorageService();
});

final biometricCryptoProvider = Provider<BiometricCryptoService>((ref) {
  return BiometricCryptoService(
    storage: ref.read(storageServiceProvider),
  );
});

final localDbServiceProvider = Provider<LocalDataStore>((ref) {
  return LocalDbService(ref.read(biometricCryptoProvider));
});

final onDeviceAiServiceProvider = Provider<OnDeviceAiService>((ref) {
  final service = OnDeviceAiService();
  ref.onDispose(service.dispose);
  return service;
});

final musicCatalogServiceProvider = Provider<MusicCatalogService>((ref) {
  final service = MusicCatalogService();
  ref.onDispose(service.dispose);
  return service;
});

final youtubeMusicServiceProvider = Provider<YouTubeMusicService>((ref) {
  return YouTubeMusicService();
});

final cloudSyncServiceProvider = Provider<CloudSyncService>((ref) {
  return CloudSyncService();
});

final photoScannerServiceProvider = Provider<PhotoScannerService>((ref) {
  return PhotoScannerService(
    ref.read(localDbServiceProvider),
    ref.read(onDeviceAiServiceProvider),
    ref.read(storageServiceProvider),
  );
});

final videoCreatorServiceProvider = Provider<VideoCreatorService>((ref) {
  return VideoCreatorService(
    ref.read(localDbServiceProvider),
    ref.read(musicCatalogServiceProvider),
  );
});

class ThemeModeNotifier extends StateNotifier<ThemeMode> {
  final StorageService _storage;

  ThemeModeNotifier(this._storage) : super(ThemeMode.system) {
    _load();
  }

  Future<void> _load() async {
    final saved = await _storage.getThemeMode();
    state = switch (saved) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
  }

  Future<void> setMode(ThemeMode mode) async {
    state = mode;
    await _storage.setThemeMode(switch (mode) {
      ThemeMode.light => 'light',
      ThemeMode.dark => 'dark',
      ThemeMode.system => 'system',
    });
  }
}

final themeModeProvider =
    StateNotifierProvider<ThemeModeNotifier, ThemeMode>((ref) {
  return ThemeModeNotifier(ref.read(storageServiceProvider));
});
