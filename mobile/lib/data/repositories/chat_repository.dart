import 'package:dio/dio.dart';

import '../../core/api_client.dart';
import '../models/chat.dart';
import '../models/json_utils.dart';

class ChatRepository {
  ChatRepository(this._dio);

  final Dio _dio;

  /// POST /api/chat.
  ///
  /// Generation runs on a local CPU model and regularly takes minutes; the
  /// per-request receive timeout is therefore longer than the default. The
  /// optional [cancelToken] powers the Stop button in the composer.
  Future<ChatResponse> ask({
    required String message,
    String? conversationId,
    int maxDepth = 4,
    bool includeDerived = false,
    CancelToken? cancelToken,
  }) {
    return guardApi(() async {
      final response = await _dio.post<dynamic>(
        '/api/chat',
        data: {
          'message': message,
          'conversation_id':
              (conversationId == null || conversationId.isEmpty) ? null : conversationId,
          'options': {
            'max_depth': maxDepth,
            'include_derived': includeDerived,
          },
        },
        cancelToken: cancelToken,
        options: Options(receiveTimeout: const Duration(minutes: 10)),
      );
      return ChatResponse.fromJson(asMap(response.data));
    });
  }
}
