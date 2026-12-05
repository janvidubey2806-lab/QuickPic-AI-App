class OccasionClassificationResult {
  final String occasion;
  final double confidence;
  final List<String> detectedLabels;
  final String evidenceSummary;

  const OccasionClassificationResult({
    required this.occasion,
    required this.confidence,
    required this.detectedLabels,
    required this.evidenceSummary,
  });
}

class OccasionSummaryModel {
  final String occasion;
  final int matchedPhotoCount;
  final double averageConfidence;
  final List<String> samplePhotoPaths;
  final List<String> topLabels;

  const OccasionSummaryModel({
    required this.occasion,
    required this.matchedPhotoCount,
    required this.averageConfidence,
    required this.samplePhotoPaths,
    required this.topLabels,
  });
}
