import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quickpic/services/biometric_crypto_service.dart';
import 'package:quickpic/services/music_catalog_service.dart';
import 'package:quickpic/services/on_device_ai_service.dart';

void main() {
  group('BiometricCryptoService (AES-256-GCM + PBKDF2 + Cosine Similarity)', () {
    test('encrypts and decrypts 128-D embeddings accurately', () async {
      final secretKey = await AesGcm.with256bits().newSecretKey();
      final crypto = BiometricCryptoService(overrideKey: secretKey);

      final raw = List<double>.generate(128, (i) => (i - 64) / 64.0);
      final normalized = BiometricCryptoService.normalize(raw);
      final encrypted = await crypto.encryptEmbedding(normalized);

      expect(encrypted, isNotEmpty);
      expect(encrypted.contains('0.984'), isFalse);

      final decrypted = await crypto.decryptEmbedding(encrypted);
      expect(decrypted.length, 128);
      for (var i = 0; i < 128; i++) {
        expect(decrypted[i], closeTo(normalized[i], 1e-9));
      }
      expect(
        BiometricCryptoService.cosineSimilarity(normalized, decrypted),
        closeTo(1.0, 1e-6),
      );
    });

    test('verifies salted PBKDF2-HMAC-SHA256 admin credentials securely', () async {
      final validInitial = await BiometricCryptoService.verifyPassword(
        'bca123',
        BiometricCryptoService.initialAdminSaltBase64,
        BiometricCryptoService.initialAdminHashBase64,
      );
      expect(validInitial, isTrue);

      final wrongPass = await BiometricCryptoService.verifyPassword(
        'wrongpass',
        BiometricCryptoService.initialAdminSaltBase64,
        BiometricCryptoService.initialAdminHashBase64,
      );
      expect(wrongPass, isFalse);

      final newSalt = BiometricCryptoService.generateSaltBase64();
      final newHash =
          await BiometricCryptoService.hashPassword('QuickPic#2026', newSalt);
      expect(
        await BiometricCryptoService.verifyPassword(
          'QuickPic#2026',
          newSalt,
          newHash,
        ),
        isTrue,
      );
    });

    test('distinguishes identical, orthogonal, and mismatched vectors', () {
      final a = BiometricCryptoService.normalize([1.0, 0.0, 0.0, 0.0]);
      final b = BiometricCryptoService.normalize([0.0, 1.0, 0.0, 0.0]);
      final c = BiometricCryptoService.normalize([-1.0, 0.0, 0.0, 0.0]);

      expect(BiometricCryptoService.cosineSimilarity(a, a), closeTo(1.0, 1e-6));
      expect(BiometricCryptoService.cosineSimilarity(a, b), closeTo(0.0, 1e-6));
      expect(BiometricCryptoService.cosineSimilarity(a, c), closeTo(-1.0, 1e-6));
    });
  });

  group('OnDeviceAiService Occasion Classification', () {
    test('detects Birthday from strong party & cake evidence', () {
      final res = OnDeviceAiService.classifyOccasionFromLabels([
        const LabelSignal('Birthday cake', 0.91),
        const LabelSignal('Balloon', 0.84),
        const LabelSignal('Candle', 0.72),
      ]);
      expect(res.occasion, 'Birthday');
      expect(res.confidence, greaterThanOrEqualTo(0.55));
    });

    test('detects Anniversary from romantic roses & champagne labels', () {
      final res = OnDeviceAiService.classifyOccasionFromLabels([
        const LabelSignal('Anniversary', 0.90),
        const LabelSignal('Roses', 0.85),
        const LabelSignal('Candlelight', 0.78),
      ]);
      expect(res.occasion, 'Anniversary');
      expect(res.confidence, greaterThanOrEqualTo(0.55));
    });

    test('detects Wedding from bridal & ceremony labels', () {
      final res = OnDeviceAiService.classifyOccasionFromLabels([
        const LabelSignal('Wedding', 0.93),
        const LabelSignal('Bride', 0.88),
        const LabelSignal('Bouquet', 0.76),
      ]);
      expect(res.occasion, 'Wedding');
      expect(res.confidence, greaterThanOrEqualTo(0.55));
    });

    test('detects Travel from scenic beach & ocean labels', () {
      final res = OnDeviceAiService.classifyOccasionFromLabels([
        const LabelSignal('Beach', 0.92),
        const LabelSignal('Ocean', 0.86),
        const LabelSignal('Sunset', 0.74),
      ]);
      expect(res.occasion, 'Travel');
    });

    test('returns General without guessing when evidence is weak or generic', () {
      final generic = OnDeviceAiService.classifyOccasionFromLabels([
        const LabelSignal('Room', 0.72),
        const LabelSignal('Wall', 0.65),
        const LabelSignal('Shirt', 0.59),
      ]);
      expect(generic.occasion, 'General');

      final empty = OnDeviceAiService.classifyOccasionFromLabels(const []);
      expect(empty.occasion, 'General');
    });

    test('detects Family when smiling group faces are present', () {
      final family = OnDeviceAiService.classifyOccasionFromLabels(
        const [
          LabelSignal('Smile', 0.82),
          LabelSignal('Picnic', 0.68),
        ],
        detectedFaces: 4,
      );
      expect(family.occasion, 'Family');
    });
  });

  group('MusicCatalogService Recommendations', () {
    test('ranks occasion-matched tracks at the top including Anniversary', () {
      final service = MusicCatalogService();
      addTearDown(service.dispose);

      expect(service.recommendForOccasion('Birthday').first.id, 'birthday_celebration');
      expect(service.recommendForOccasion('Anniversary').first.id, 'anniversary_romance');
      expect(service.recommendForOccasion('Wedding').first.id, 'wedding_romance');
      expect(service.recommendForOccasion('Travel').first.id, 'travel_adventure');
    });
  });
}
