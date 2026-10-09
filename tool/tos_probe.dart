// TOS 凭证连通性探针：PUT → exists → GET → 清理。
// 用法：dart run tool/tos_probe.dart
import 'dart:typed_data';

import 'package:chongji/core/cloud/tos_client.dart';
import 'package:chongji/core/cloud/tos_defaults.dart';

Future<void> main() async {
  final client = TosClient(
    endpoint: TosDefaults.endpoint,
    bucket: TosDefaults.bucket,
    accessKey: TosDefaults.accessKey,
    secretKey: TosDefaults.secretKey,
  );
  const key = 'spaces/_probe/chongji-probe.txt';
  const body = 'chongji tos probe';

  print('endpoint: ${TosDefaults.endpoint}  bucket: ${TosDefaults.bucket}');
  print('ak: ${TosDefaults.accessKey.substring(0, 8)}…');

  try {
    await client.put(key, Uint8List.fromList(body.codeUnits));
    print('PUT  ✓ 写入成功（AK/SK 签名有效）');
  } catch (e) {
    print('PUT  ✗ $e');
    return;
  }
  try {
    final ok = await client.exists(key);
    print('EXISTS ${ok ? '✓' : '✗（对象不存在）'}');
  } catch (e) {
    print('EXISTS ✗ $e');
  }
  try {
    final got = await client.publicGet(key);
    print('GET  ${got == null ? '✗ 公共读失败（桶可能未开公共读）' : '✓ 公共读成功：${utf8ish(got)}'}');
  } catch (e) {
    print('GET  ✗ $e');
  }
}

String utf8ish(Uint8List b) => String.fromCharCodes(b);
