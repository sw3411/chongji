// 家庭邀请码诊断（纯 Dart，不依赖 Flutter）：
// keyring 存在性 → 密码解锁 → manifest 解密与凭证检查 → data.enc 存在性。
// 用法：dart run tool/invite_probe.dart 'CJINV1-…'
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:chongji/core/cloud/space_crypto.dart';
import 'package:chongji/core/cloud/tos_client.dart';

Future<void> main(List<String> args) async {
  if (args.isEmpty) {
    stderr.writeln('用法：dart run tool/invite_probe.dart <CJINV1-…>');
    exit(1);
  }
  final b64 = args[0].substring(args[0].indexOf('CJINV1-') + 7)
      .split(RegExp(r'[^A-Za-z0-9_-]')).first;
  final padded = b64 + '=' * ((4 - b64.length % 4) % 4);
  final Map<String, dynamic> j;
  try {
    j = jsonDecode(utf8.decode(base64Url.decode(padded)))
        as Map<String, dynamic>;
  } catch (_) {
    print('PARSE ✗ 邀请码格式不正确');
    exit(1);
  }
  final e = j['e'] as String, b = j['b'] as String;
  final code = j['c'] as String, pass = j['p'] as String;
  print('PARSE ✓ endpoint=$e bucket=$b');
  print('      code=$code pass=$pass');

  final anon = TosClient(endpoint: e, bucket: b, accessKey: '', secretKey: '');

  final keyringBytes = await anon.publicGet('spaces/$code/keyring.json');
  if (keyringBytes == null) {
    print('KEYRING ✗ 不存在（家庭码错误，或桶里没有这个空间）');
    return;
  }
  print('KEYRING ✓ 存在（${keyringBytes.length} 字节）');

  final Map<String, dynamic> keyring;
  try {
    keyring = jsonDecode(utf8.decode(keyringBytes)) as Map<String, dynamic>;
  } catch (_) {
    print('KEYRING ✗ 内容不是 JSON');
    return;
  }
  try {
    final key = await SpaceCrypto.unwrapKey(
        keyring['pass'] as Map<String, dynamic>, pass);
    print('PASSWORD ✓ 密码正确，dataKey 已解开');

    final mBytes = await anon.publicGet('spaces/$code/manifest.enc');
    if (mBytes == null) {
      print('MANIFEST ✗ 缺 manifest.enc');
      return;
    }
    final m = await SpaceCrypto.decryptJson(key, mBytes);
    final ak = (m['ak'] as String?) ?? '';
    final sk = (m['sk'] as String?) ?? '';
    final members = (m['members'] as List? ?? const []);
    print('MANIFEST ✓ v${m['version']} pet=${m['petName']} '
        'ownerId=${(m['ownerId'] as String?)?.isEmpty ?? true ? "(旧空间未升级)" : "有"}');
    print('         成员 ${members.length} 人：'
        '${members.map((x) => "${x['name']}(${x['role']})").join('、')}');
    print('CRED ${ak.isNotEmpty && sk.isNotEmpty ? '✓ 含写入凭证（凭码可直接加入并写入）' : '✗ 无凭证（旧版空间，需主人升级后才能凭码加入）'}');
    final dBytes = await anon.publicGet('spaces/$code/data.enc');
    print('DATA ${dBytes == null ? '✗ 缺 data.enc' : '✓ 存在（${dBytes.length} 字节）'}');
  } on SpaceAuthException {
    try {
      await SpaceCrypto.unwrapKey(
          keyring['recovery'] as Map<String, dynamic>, pass);
      print('PASSWORD ~ 这串是恢复码而非密码（可以解开）');
    } catch (_) {
      print('PASSWORD ✗ 密码不正确（keyring 在，但这个密码解不开）');
    }
  } catch (err) {
    print('STEP ✗ $err');
  }
}
