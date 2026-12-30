import 'dart:convert';

import 'package:http/http.dart' as http;

/// 内存版 CloudBase（登录 + PostgREST 的最小子集），模拟尚未执行加固脚本、
/// 没有 /rpc 函数的云端。支持同步引擎用到的过滤：eq / is.null。
class FakeCloud {
  final Map<String, List<Map<String, dynamic>>> tables = {};
  final List<http.Request> requests = [];

  static const _keys = {
    'families': ['code'],
    'family_keyrings': ['code'],
    'family_images': ['code', 'name'],
    'family_pair_codes': ['id'],
  };
  static const _bytea = {'bytes', 'data_enc'};

  /// 每次处理 PATCH 之前调用（模拟别人抢先提交）。
  void Function()? beforePatch;

  Future<http.Response> handle(http.Request req, String uid) async {
    final path = req.url.path;
    if (path.contains('/signin/anonymously')) {
      return _json({'access_token': uid, 'expires_in': 7200, 'sub': uid});
    }
    requests.add(req);
    if (path.contains('/rpc/')) return http.Response('{}', 404);
    final rows = tables.putIfAbsent(path.split('/').last, () => []);
    final q = Uri.splitQueryString(req.url.query);
    bool match(Map<String, dynamic> r) => q.entries.every((e) {
          if (const {'select', 'limit', 'offset', 'order'}.contains(e.key)) {
            return true;
          }
          if (e.value == 'is.null') return r[e.key] == null;
          if (e.value.startsWith('eq.')) {
            return '${r[e.key]}' == e.value.substring(3);
          }
          throw UnsupportedError('${e.key}=${e.value}');
        });
    Map<String, dynamic> project(Map<String, dynamic> r) {
      final cols = q['select'] ?? '*';
      return {
        for (final e in r.entries)
          if (cols == '*' || cols.split(',').contains(e.key)) e.key: e.value,
      };
    }

    switch (req.method) {
      case 'GET':
        final from = int.parse(q['offset'] ?? '0');
        final limit = int.parse(q['limit'] ?? '1000');
        return _json(
            rows.where(match).skip(from).take(limit).map(project).toList());
      case 'POST':
        for (final raw in jsonDecode(req.body) as List) {
          final row = _store(raw as Map<String, dynamic>);
          final keys = _keys[path.split('/').last] ?? const ['id'];
          rows.removeWhere((r) => keys.every((k) => r[k] == row[k]));
          rows.add(row);
        }
        return http.Response('', 201);
      case 'PATCH':
        beforePatch?.call();
        final hit = rows.where(match).toList();
        for (final r in hit) {
          r.addAll(_store(jsonDecode(req.body) as Map<String, dynamic>));
        }
        return _json(hit.map(project).toList());
      case 'DELETE':
        rows.removeWhere(match);
        return http.Response('', 204);
    }
    return http.Response('', 405);
  }

  static Map<String, dynamic> _store(Map<String, dynamic> row) => {
        for (final e in row.entries)
          e.key: _bytea.contains(e.key)
              ? '\\x${utf8.encode('${e.value}').map((b) => b.toRadixString(16).padLeft(2, '0')).join()}'
              : e.value,
      };

  static http.Response _json(Object body) => http.Response(
        jsonEncode(body),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
}
