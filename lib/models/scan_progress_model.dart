enum ScanStatus {
  idle,
  requestingPermission,
  permissionDenied,
  limitedPermission,
  scanning,
  paused,
  completed,
  cancelled,
  error,
}

class ScanProgressState {
  final ScanStatus status;
  final int totalDiscovered;
  final int processedCount;
  final int skippedAlreadyScanned;
  final int matchedCount;
  final int failedCount;
  final String? currentFileName;
  final String? errorMessage;

  const ScanProgressState({
    this.status = ScanStatus.idle,
    this.totalDiscovered = 0,
    this.processedCount = 0,
    this.skippedAlreadyScanned = 0,
    this.matchedCount = 0,
    this.failedCount = 0,
    this.currentFileName,
    this.errorMessage,
  });

  double get progress {
    if (totalDiscovered <= 0) return 0;
    return (processedCount / totalDiscovered).clamp(0.0, 1.0);
  }

  bool get isRunning =>
      status == ScanStatus.scanning ||
      status == ScanStatus.requestingPermission;

  ScanProgressState copyWith({
    ScanStatus? status,
    int? totalDiscovered,
    int? processedCount,
    int? skippedAlreadyScanned,
    int? matchedCount,
    int? failedCount,
    String? currentFileName,
    bool clearError = false,
    String? errorMessage,
  }) {
    return ScanProgressState(
      status: status ?? this.status,
      totalDiscovered: totalDiscovered ?? this.totalDiscovered,
      processedCount: processedCount ?? this.processedCount,
      skippedAlreadyScanned:
          skippedAlreadyScanned ?? this.skippedAlreadyScanned,
      matchedCount: matchedCount ?? this.matchedCount,
      failedCount: failedCount ?? this.failedCount,
      currentFileName: currentFileName ?? this.currentFileName,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}
