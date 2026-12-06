import 'package:dio/dio.dart';

import 'errors.dart';

/// Builds a Dio client for one backend URL/key pair.
///
/// The API key is attached by an interceptor rather than baked into the
/// BaseOptions so it can never be logged as part of a request dump. Secrets are
/// never printed by this layer.
Dio buildDio({required String baseUrl, required String apiKey}) {
  final normalized = normalizeBaseUrl(baseUrl);
  final dio = Dio(
    BaseOptions(
      baseUrl: normalized,
      connectTimeout: const Duration(seconds: 15),
      sendTimeout: const Duration(seconds: 30),
      receiveTimeout: const Duration(seconds: 45),
      contentType: 'application/json',
      responseType: ResponseType.json,
      headers: const {
        'Accept': 'application/json',
        'X-Client': 'cybergraph-flutter',
      },
    ),
  );
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) {
        final key = apiKey.trim();
        if (key.isNotEmpty) options.headers['X-API-Key'] = key;
        handler.next(options);
      },
    ),
  );
  return dio;
}

String normalizeBaseUrl(String value) {
  return value.trim().replaceAll(RegExp(r'/+$'), '');
}

/// Executes a request and translates Dio failures into [AppException].
/// Centralised here so every repository exposes the same typed failures.
Future<T> guardApi<T>(Future<T> Function() call) async {
  try {
    return await call();
  } on AppException {
    rethrow;
  } on DioException catch (error) {
    throw mapDioException(error);
  } on FormatException {
    throw const UnknownApiException('The backend response could not be read.');
  } on TypeError {
    throw const UnknownApiException('The backend returned an unexpected response shape.');
  }
}
