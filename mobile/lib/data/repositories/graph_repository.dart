import 'package:dio/dio.dart';

import '../../core/api_client.dart';
import '../../core/errors.dart';
import '../models/chat.dart';
import '../models/entity.dart';
import '../models/json_utils.dart';
import '../models/search.dart';
import '../models/stats.dart';

class GraphRepository {
  GraphRepository(this._dio);

  final Dio _dio;

  Future<GraphStatistics> statistics() {
    return guardApi(() async {
      final response = await _dio.get<dynamic>('/api/statistics');
      return GraphStatistics.fromJson(asMap(response.data));
    });
  }

  Future<HealthStatus> health() {
    return guardApi(() async {
      final response = await _dio.get<dynamic>('/api/health');
      return HealthStatus.fromJson(asMap(response.data));
    });
  }

  Future<List<SearchResult>> search(
    String query, {
    String? type,
    int limit = 15,
    CancelToken? cancelToken,
  }) {
    return guardApi(() async {
      final response = await _dio.get<dynamic>(
        '/api/graph/search',
        queryParameters: {
          'q': query,
          'limit': limit,
          if (type != null && type.isNotEmpty) 'type': type,
        },
        cancelToken: cancelToken,
      );
      final body = asMap(response.data);
      return asMapList(body['results']).map(SearchResult.fromJson).toList();
    });
  }

  /// GET /api/graph/entity/{entity_id}. A 404 is a normal "not in the loaded
  /// graph" outcome and is represented as null for UI empty states.
  Future<EntityDetails?> entity(String id) async {
    try {
      return await guardApi(() async {
        final response = await _dio.get<dynamic>(
          '/api/graph/entity/${Uri.encodeComponent(id)}',
        );
        return EntityDetails.fromJson(asMap(response.data));
      });
    } on NotFoundException {
      return null;
    }
  }

  /// GET /api/graph/path.
  Future<List<GraphPathModel>> path(
    String from,
    String to, {
    int maxDepth = 4,
    CancelToken? cancelToken,
  }) {
    return guardApi(() async {
      final response = await _dio.get<dynamic>(
        '/api/graph/path',
        queryParameters: {'from': from, 'to': to, 'max_depth': maxDepth},
        cancelToken: cancelToken,
      );
      final body = asMap(response.data);
      return asMapList(body['paths']).map(GraphPathModel.fromJson).toList();
    });
  }
}
