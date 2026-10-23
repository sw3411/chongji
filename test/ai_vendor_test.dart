import 'dart:convert';

import 'package:chongji/core/ai/ai_client.dart';
import 'package:chongji/core/ai/ai_config.dart';
import 'package:chongji/core/ai/ai_vendors.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// AI 配置简化：厂商目录入库、地址反查、模型列表实时拉取与解析。
void main() {
  group('厂商预置目录', () {
    test('id 与地址唯一，默认模型在回退清单里', () {
      final ids = aiVendors.map((v) => v.id).toList();
      expect(ids.toSet().length, ids.length, reason: 'id 不能重复');
      final urls = aiVendors.map((v) => normalizeBaseUrl(v.baseUrl)).toList();
      expect(urls.toSet().length, urls.length, reason: 'baseUrl 不能重复');
      for (final v in aiVendors) {
        expect(v.name.trim(), isNotEmpty);
        expect(v.defaultModel.trim(), isNotEmpty);
        expect(v.fallbackModels, contains(v.defaultModel),
            reason: '${v.id} 的默认模型必须在回退清单里，否则离线选不到');
      }
    });

    test('本地服务（Ollama）不要求 Key，其余要求 Key', () {
      expect(aiVendorById('ollama')!.requiresKey, isFalse);
      expect(aiVendorById('deepseek')!.requiresKey, isTrue);
      expect(aiVendorById('unknown-id'), isNull);
    });

    test('按地址反查厂商（老配置只有 baseUrl）', () {
      expect(aiVendorByUrl('https://api.deepseek.com/v1/')!.id, 'deepseek');
      expect(aiVendorByUrl('  https://api.moonshot.cn/v1  ')!.id, 'moonshot');
      expect(aiVendorByUrl('http://localhost:11434/v1')!.id, 'ollama');
      expect(aiVendorByUrl('https://my-gateway.local/v1'), isNull);
      expect(aiVendorByUrl(''), isNull);
      expect(normalizeBaseUrl('https://x.y/v1///'), 'https://x.y/v1');
    });
  });

  group('AiConfig 兼容与就绪判定', () {
    test('老配置（无 provider）按地址推断厂商', () {
      final c = AiConfig.fromJson(const {
        'enabled': true,
        'baseUrl': 'https://api.deepseek.com/v1',
        'model': 'deepseek-chat',
        'apiKey': '',
      });
      expect(c.provider, 'deepseek');
    });

    test('provider 随 JSON 往返保留', () {
      final c = AiConfig(
        enabled: true,
        provider: 'zhipu',
        baseUrl: 'https://open.bigmodel.cn/api/paas/v4',
        apiKey: 'k',
        model: 'glm-4-flash',
      );
      final back = AiConfig.fromJson(c.toJson());
      expect(back.provider, 'zhipu');
      expect(back.baseUrl, c.baseUrl);
    });

    test('isReady：需要 Key；本地服务可免 Key；模型不能为空', () {
      final ready = AiConfig(
        enabled: true,
        provider: 'deepseek',
        baseUrl: 'https://api.deepseek.com/v1',
        apiKey: 'sk-x',
        model: 'deepseek-chat',
      );
      expect(ready.isReady, isTrue);

      final noKey = AiConfig(
        enabled: true,
        provider: 'deepseek',
        baseUrl: 'https://api.deepseek.com/v1',
        model: 'deepseek-chat',
      );
      expect(noKey.isReady, isFalse);

      final local = AiConfig(
        enabled: true,
        provider: 'ollama',
        baseUrl: 'http://localhost:11434/v1',
        model: 'qwen2.5:7b',
      );
      expect(local.isReady, isTrue, reason: '本地服务不校验 Key');

      final noModel = AiConfig(
        enabled: true,
        provider: 'deepseek',
        baseUrl: 'https://api.deepseek.com/v1',
        apiKey: 'sk-x',
        model: '',
      );
      expect(noModel.isReady, isFalse, reason: '只有地址+Key 请求必然 400');
    });
  });

  group('模型列表解析（兼容各家格式）', () {
    test('OpenAI 风格 {data:[{id}]}，过滤 embedding/语音/图像', () {
      final body = jsonEncode({
        'object': 'list',
        'data': [
          {'id': 'gpt-4o-mini'},
          {'id': 'gpt-4o'},
          {'id': 'text-embedding-3-small'},
          {'id': 'whisper-1'},
          {'id': 'dall-e-3'},
        ],
      });
      final ids = AiClient.parseModelIds(body);
      expect(ids, containsAll(['gpt-4o-mini', 'gpt-4o']));
      expect(ids.any((e) => e.contains('embedding')), isFalse);
      expect(ids.any((e) => e.contains('whisper')), isFalse);
      expect(ids.any((e) => e.contains('dall-e')), isFalse);
      expect(ids, equals([...ids]..sort()), reason: '应排序便于查找');
    });

    test('Ollama 风格 {models:[{name}]}', () {
      final body = jsonEncode({
        'models': [
          {'name': 'qwen2.5:7b'},
          {'name': 'llama3.1:8b'},
        ],
      });
      expect(AiClient.parseModelIds(body), ['llama3.1:8b', 'qwen2.5:7b']);
    });

    test('裸数组与 {result:[...]} 变体', () {
      expect(AiClient.parseModelIds('["a","b"]'), ['a', 'b']);
      expect(
        AiClient.parseModelIds(jsonEncode({
          'result': [
            {'model': 'x'},
          ],
        })),
        ['x'],
      );
    });

    test('非 JSON / 空结构返回空列表（不抛）', () {
      expect(AiClient.parseModelIds('<html>502</html>'), isEmpty);
      expect(AiClient.parseModelIds('{}'), isEmpty);
      expect(AiClient.parseModelIds('{"data":[]}'), isEmpty);
    });
  });

  group('AiClient.listModels（实时获取）', () {
    AiConfig cfg(String baseUrl, {String key = 'sk-probe'}) => AiConfig(
          enabled: true,
          baseUrl: baseUrl,
          apiKey: key,
          model: 'm',
        );

    test('200：走 GET {base}/models 并带 Bearer', () async {
      late http.Request captured;
      final client = AiClient(
        cfg('https://api.deepseek.com/v1/'),
        inner: MockClient((req) async {
          captured = req;
          return http.Response(
            jsonEncode({
              'data': [
                {'id': 'deepseek-chat'},
                {'id': 'deepseek-reasoner'},
              ],
            }),
            200,
          );
        }),
      );
      final models = await client.listModels();
      expect(captured.method, 'GET');
      expect(captured.url.toString(), 'https://api.deepseek.com/v1/models');
      expect(captured.headers['Authorization'], 'Bearer sk-probe');
      expect(models, ['deepseek-chat', 'deepseek-reasoner']);
    });

    test('401 → 可读的「Key 无效」，供 UI 回退预置清单', () async {
      final client = AiClient(
        cfg('https://api.deepseek.com/v1'),
        inner: MockClient((req) async => http.Response(
              jsonEncode({
                'error': {'message': 'Authentication Fails'},
              }),
              401,
            )),
      );
      await expectLater(
        client.listModels(),
        throwsA(
          isA<AiException>().having(
            (e) => e.message,
            'message',
            contains('无效'),
          ),
        ),
      );
    });

    test('404 → 提示可手动填写模型名', () async {
      final client = AiClient(
        cfg('https://my-gateway.local/v1'),
        inner: MockClient((req) async => http.Response('not found', 404)),
      );
      await expectLater(
        client.listModels(),
        throwsA(
          isA<AiException>().having(
            (e) => e.message,
            'message',
            contains('手动填写'),
          ),
        ),
      );
    });

    test('地址为空直接报错，不发请求', () async {
      final client = AiClient(
        AiConfig(enabled: true, baseUrl: '', apiKey: 'k', model: 'm'),
        inner: MockClient((req) async => fail('不应发请求')),
      );
      await expectLater(client.listModels(), throwsA(isA<AiException>()));
    });
  });
}
