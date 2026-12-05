class AppException implements Exception {
  final String message;
  final int? statusCode;
  final bool isNetworkError;

  const AppException(
    this.message, {
    this.statusCode,
    this.isNetworkError = false,
  });

  @override
  String toString() => message;
}
