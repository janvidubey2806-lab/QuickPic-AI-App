enum MatchThresholdMode {
  strict('Strict', 0.50, 'Ultra-strict — solo & crystal-clear group matches only'),
  balanced('Balanced', 0.40, 'Recommended — accurate solo, group & video matching without false matches'),
  broad('Broad', 0.34, 'Finds distant, motion-blurred or side-profile shots');

  final String label;
  final double threshold;
  final String description;

  const MatchThresholdMode(this.label, this.threshold, this.description);

  static MatchThresholdMode fromName(String? value) {
    return MatchThresholdMode.values.firstWhere(
      (m) => m.name == value,
      orElse: () => MatchThresholdMode.balanced,
    );
  }
}

class UserProfileModel {
  final String id;
  final String displayName;
  final bool biometricConsentAccepted;
  final DateTime? biometricConsentAt;
  final String? selfiePath;
  final bool hasFaceProfile;
  final MatchThresholdMode thresholdMode;
  final DateTime createdAt;
  final DateTime updatedAt;

  const UserProfileModel({
    required this.id,
    required this.displayName,
    required this.biometricConsentAccepted,
    this.biometricConsentAt,
    this.selfiePath,
    required this.hasFaceProfile,
    required this.thresholdMode,
    required this.createdAt,
    required this.updatedAt,
  });

  UserProfileModel copyWith({
    String? id,
    String? displayName,
    bool? biometricConsentAccepted,
    DateTime? biometricConsentAt,
    String? selfiePath,
    bool clearSelfie = false,
    bool? hasFaceProfile,
    MatchThresholdMode? thresholdMode,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return UserProfileModel(
      id: id ?? this.id,
      displayName: displayName ?? this.displayName,
      biometricConsentAccepted:
          biometricConsentAccepted ?? this.biometricConsentAccepted,
      biometricConsentAt: biometricConsentAt ?? this.biometricConsentAt,
      selfiePath: clearSelfie ? null : (selfiePath ?? this.selfiePath),
      hasFaceProfile: hasFaceProfile ?? this.hasFaceProfile,
      thresholdMode: thresholdMode ?? this.thresholdMode,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toDbMap() {
    return {
      'id': id,
      'display_name': displayName,
      'biometric_consent_accepted': biometricConsentAccepted ? 1 : 0,
      'biometric_consent_at': biometricConsentAt?.toIso8601String(),
      'selfie_path': selfiePath,
      'has_face_profile': hasFaceProfile ? 1 : 0,
      'threshold_mode': thresholdMode.name,
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
    };
  }

  factory UserProfileModel.fromDbMap(Map<String, dynamic> map) {
    return UserProfileModel(
      id: map['id']?.toString() ?? 'local_owner',
      displayName: map['display_name']?.toString() ?? '',
      biometricConsentAccepted:
          (map['biometric_consent_accepted'] as int? ?? 0) == 1,
      biometricConsentAt: map['biometric_consent_at'] != null
          ? DateTime.tryParse(map['biometric_consent_at'].toString())
          : null,
      selfiePath: map['selfie_path']?.toString(),
      hasFaceProfile: (map['has_face_profile'] as int? ?? 0) == 1,
      thresholdMode: MatchThresholdMode.fromName(
        map['threshold_mode']?.toString(),
      ),
      createdAt: DateTime.tryParse(map['created_at']?.toString() ?? '') ??
          DateTime.now(),
      updatedAt: DateTime.tryParse(map['updated_at']?.toString() ?? '') ??
          DateTime.now(),
    );
  }
}
