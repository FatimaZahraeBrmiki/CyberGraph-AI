import 'package:dio/dio.dart';

/// Typed, user-facing errors. Raw stack traces are never shown in the UI.
sealed class AppException implements Exception {
  const AppException(this.message, {this.code});

  final String message;
  final String? code;

  String get title;

  @override
  String toString() => '$runtimeType($code): $message';
}

class AuthorizationException extends AppException {
  const AuthorizationException(super.message, {super.code});

  @override
  String get title => 'API key required';
}

class RateLimitedException extends AppException {
  const RateLimitedException(super.message, {super.code});

  @override
  String get title => 'Rate limit reached';
}

class ServiceUnavailableException extends AppException {
  const ServiceUnavailableException(super.message, {super.code});

  @override
  String get title => 'Service unavailable';
}

class NetworkException extends AppException {
  const NetworkException(super.message, {super.code});

  @override
  String get title => 'Network error';
}

class TimeoutException extends AppException {
  const TimeoutException(super.message, {super.code});

  @override
  String get title => 'Request timed out';
}

class BadRequestException extends AppException {
  const BadRequestException(super.message, {super.code});

  @override
  String get title => 'Request rejected';
}

class NotFoundException extends AppException {
  const NotFoundException(super.message, {super.code});

  @override
  String get title => 'Not found';
}

class RequestCancelledException extends AppException {
  const RequestCancelledException([super.message = 'The request was cancelled.'])
      : super(code: 'cancelled');

  @override
  String get title => 'Request cancelled';
}

class UnknownApiException extends AppException {
  const UnknownApiException(super.message, {super.code});

  @override
  String get title => 'Unexpected error';
}

/// Maps every Dio failure to the typed surface above.
AppException mapDioException(DioException error) {
  final response = error.response;
  if (response != null) {
    String? code;
    String? message;
    final data = response.data;
    if (data is Map) {
      final body = data['error'] ?? data['detail'];
      if (body is Map) {
        code = body['code']?.toString();
        message = body['message']?.toString();
      } else if (body is String) {
        message = body;
      }
    }
    final status = response.statusCode ?? 0;
    message ??= switch (status) {
      401 => 'A valid API key is required. Add it in Settings.',
      403 => 'This request is not allowed.',
      404 => 'The requested entity is not in the loaded graph.',
      409 => 'Another operation is already running.',
      413 => 'The request is too large.',
      422 => 'The request was rejected by validation.',
      429 => 'Too many requests. Wait a moment and retry.',
      503 => 'The knowledge graph or local model is unavailable.',
      _ => 'The backend returned HTTP $status.',
    };
    final exception = switch (status) {
      400 || 422 => BadRequestException(message, code: code),
      401 || 403 => AuthorizationException(message, code: code),
      404 => NotFoundException(message, code: code),
      409 => BadRequestException(message, code: code),
      413 => BadRequestException(message, code: code),
      429 => RateLimitedException(message, code: code),
      500 => UnknownApiException(message, code: code),
      502 || 503 || 504 => ServiceUnavailableException(message, code: code),
      _ => UnknownApiException(message, code: code),
    };
    return exception;
  }

  switch (error.type) {
    case DioExceptionType.connectionTimeout:
    case DioExceptionType.sendTimeout:
    case DioExceptionType.receiveTimeout:
      return const TimeoutException(
        'The backend took too long to answer. Local models can be slow on first run; retry in a moment.',
      );
    case DioExceptionType.connectionError:
      return NetworkException(
        'Could not reach the backend. Check the backend URL in Settings and that the server is running.',
      );
    case DioExceptionType.cancel:
      return const RequestCancelledException();
    default:
      return UnknownApiException(error.message ?? 'Unknown network failure.');
  }
}
