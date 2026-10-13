import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'dart:io';
import 'cb_client.dart';

/// 社交层客户端：好友 + 公开时刻（点赞/评论）。
///
/// 架构说明：家庭数据是 E2E 加密的（云端零知识）；社交层（好友/全网动态）
/// 天然需要服务端可读——所以独立建表，用户主动选择「朋友/全网」可见的
/// 时刻才进入这一层（明文存储），家庭可见的时刻不离开加密层。
class CbSocial {
  CbSocial(this._cb);
  final CbClient _cb;

  // ---------- 用户镜像 ----------

  /// 登录后同步本人信息到 users 表（手机号寻址的基础）。
  Future<void> upsertMyProfile() async {
    await _cb.ensureSession();
    final p = await _cb.profile();
    final sub = _cb.sub;
    if (sub == null || sub.isEmpty) return;
    // 归一：CloudBase 返回 '+86 138...'（带空格），统一存无空格 '+86138...'。
    final rawPhone = (p['phone_number'] as String?) ?? '';
    final phone = rawPhone.replaceAll(' ', '');
    final name = (p['name'] as String?) ?? '';
    await _cb.pgInsert('users', {
      'sub': sub,
      'phone': phone,
      'name': name,
      'updatedAt': DateTime.now().toIso8601String(),
    });
  }

  /// 按手机号查用户（加好友用）。
  Future<Map<String, dynamic>?> findByPhone(String phone) async {
    final phoneArg = (phone.startsWith('+') ? phone : '+86$phone')
        .replaceAll(' ', '');
    final rows = await _cb.pgQuery('users', 'phone=eq.$phoneArg',
        select: 'sub,name,phone', limit: 1);
    return rows.isEmpty ? null : rows.first;
  }

  // ---------- 好友 ----------

  /// 发好友申请（对方手机号）。返回错误信息或 null=成功。
  Future<String?> requestFriend(String phone) async {
    await upsertMyProfile();
    final me = _cb.sub!;
    final target = await findByPhone(phone);
    if (target == null) return '该手机号未注册宠迹';
    final targetSub = target['sub'] as String;
    if (targetSub == me) return '不能添加自己';
    // 已有任一方向的好友关系？
    final either = await _cb.pgQuery('friendships',
        'or=(requester_sub.eq.$me,and(addressee_sub.eq.$targetSub)),'
        'or=(requester_sub.eq.$targetSub,and(addressee_sub.eq.$me))',
        limit: 5);
    for (final r in either) {
      if (r['status'] == 'accepted') return '你们已经是好友';
      if (r['status'] == 'pending') return '已有待处理的好友申请';
    }
    await _cb.pgInsert('friendships', {
      'id': 'fs-${DateTime.now().microsecondsSinceEpoch}',
      'requesterSub': me,
      'addresseeSub': targetSub,
      'status': 'pending',
      'createdAt': DateTime.now().toIso8601String(),
    });
    return null;
  }

  /// 我收到的好友申请。
  Future<List<Map<String, dynamic>>> pendingRequests() async {
    await _cb.ensureSession();
    return _cb.pgQuery('friendships',
        'addressee_sub=eq.${_cb.sub}&status=eq.pending',
        select: 'id,requester_sub,requester_name,status,created_at',
        order: 'created_at.desc', limit: 50);
  }

  /// 申请发起方的名字（联表查询用简化法：查 users）。
  Future<String> nameOf(String sub) async {
    final rows = await _cb.pgQuery('users', 'sub=eq.$sub',
        select: 'name,phone', limit: 1);
    if (rows.isEmpty) return '宠友';
    final n = rows.first['name'] as String?;
    if (n != null && n.isNotEmpty) return n;
    final ph = rows.first['phone'] as String? ?? '';
    return ph.length >= 7 ? '${ph.substring(0, ph.length - 4)}****' : '宠友';
  }

  /// 接受 / 拒绝申请。
  Future<void> handleRequest(String friendshipId, bool accept) async {
    await _cb.pgUpdateWhere('friendships', 'id=eq.$friendshipId', {
      'status': accept ? 'accepted' : 'rejected',
      'handledAt': DateTime.now().toIso8601String(),
    });
  }

  /// 我的好友列表（双向 accepted）。
  Future<List<Map<String, dynamic>>> friends() async {
    await _cb.ensureSession();
    final me = _cb.sub!;
    final out = <Map<String, dynamic>>[];
    final rows = await _cb.pgQuery('friendships', 'status=eq.accepted',
        select: 'requester_sub,addressee_sub', limit: 200);
    for (final r in rows) {
      final req = r['requesterSub'] as String;
      final addr = r['addresseeSub'] as String;
      if (req == me) {
        out.add({'sub': addr});
      } else if (addr == me) {
        out.add({'sub': req});
      }
    }
    // 批量补名字。
    for (final f in out) {
      f['name'] = await nameOf(f['sub'] as String);
    }
    return out;
  }

  /// 好友 sub 列表（feed 过滤用）。
  Future<Set<String>> friendSubs() async {
    final list = await friends();
    return list.map((f) => f['sub'] as String).toSet();
  }

  // ---------- 公开时刻 ----------

  /// 发布到社交层（visibility: friends / public）。
  Future<void> publishMoment({
    required String text,
    required List<String> imageUrls,
    required String petName,
    required String visibility,
  }) async {
    await upsertMyProfile();
    await _cb.pgInsert('public_moments', {
      'id': 'pm-${DateTime.now().microsecondsSinceEpoch}',
      'ownerSub': _cb.sub!,
      'ownerName': await nameOf(_cb.sub!),
      'petName': petName,
      'text': text,
      'imageUrls': imageUrls,
      'visibility': visibility,
      'createdAt': DateTime.now().toIso8601String(),
    });
  }

  /// 发布动态（带图片）：图片 base64 入 social_images 表（与家庭图同模式，
  /// 但明文——社交层用户主动公开）。图片与动态用 momentId 关联，feed 按需拉取。
  Future<void> publishMomentWithImages({
    required String text,
    required List<String> localImagePaths,
    required String petName,
    required String visibility,
  }) async {
    await upsertMyProfile();
    // 先建动态拿 id，再挂图。
    final momentId =
        'pm-${DateTime.now().microsecondsSinceEpoch}';
    await _cb.pgInsert('public_moments', {
      'id': momentId,
      'ownerSub': _cb.sub!,
      'ownerName': await nameOf(_cb.sub!),
      'petName': petName,
      'text': text,
      'imageUrls': <String>[],
      'visibility': visibility,
      'createdAt': DateTime.now().toIso8601String(),
    });
    var idx = 0;
    for (final path in localImagePaths.take(3)) {
      try {
        // 发布前压缩：长边 1080 / 质量 82——原图 2-5MB → 150-300KB。
        // 压缩失败回退原图（>4MB 则跳过该图）。
        Uint8List bytes;
        try {
          bytes = await FlutterImageCompress.compressWithFile(
            path,
            minWidth: 1080,
            minHeight: 1080,
            quality: 82,
          ) ?? await File(path).readAsBytes();
        } catch (_) {
          bytes = await File(path).readAsBytes();
        }
        if (bytes.length > 4 * 1024 * 1024) continue; // 兜底上限
        final b64 = base64Encode(bytes);
        await _cb.pgInsert('social_images', {
          'id': 'si-$momentId-$idx',
          'momentId': momentId,
          'idx': idx,
          'bytes': b64,
        });
        idx++;
      } catch (_) {
        // 单图失败跳过。
      }
    }
  }

  /// 拉某条动态的图片（base64 列表，按 idx 排序）。
  Future<List<String>> imagesOf(String momentId) async {
    final rows = await _cb.pgQuery('social_images',
        'moment_id=eq.$momentId&select=bytes',
        order: 'idx.asc', limit: 10);
    return rows.map((r) => '${r['bytes']}').toList();
  }

  /// 某用户的全部公开动态（好友主页）。
  Future<List<Map<String, dynamic>>> momentsOf(String ownerSub,
      {int limit = 50}) async {
    await _cb.ensureSession();
    return _cb.pgQuery('public_moments', 'owner_sub=eq.$ownerSub',
        select: 'id,owner_sub,owner_name,pet_name,text,image_urls,'
            'visibility,like_count,comment_count,created_at',
        order: 'created_at.desc', limit: limit);
  }

  /// 拉动态：scope=friends（好友+自己）/ public（全部公开）。
  Future<List<Map<String, dynamic>>> feed(String scope,
      {int limit = 30}) async {
    await _cb.ensureSession();
    if (scope == 'public') {
      return _cb.pgQuery('public_moments', 'visibility=eq.public',
          select: 'id,owner_sub,owner_name,pet_name,text,image_urls,'
              'visibility,like_count,comment_count,created_at',
          order: 'created_at.desc', limit: limit);
    }
    final subs = await friendSubs();
    subs.add(_cb.sub!);
    // friends 可见 = visibility in (friends, public) 且 owner 在好友集。
    final all = <Map<String, dynamic>>[];
    for (final vis in ['friends', 'public']) {
      final rows = await _cb.pgQuery('public_moments', 'visibility=eq.$vis',
          select: 'id,owner_sub,owner_name,pet_name,text,image_urls,'
              'visibility,like_count,comment_count,created_at',
          order: 'created_at.desc', limit: limit);
      all.addAll(rows.where((r) => subs.contains(r['ownerSub'])));
    }
    all.sort((a, b) => ('${b['createdAt']}').compareTo('${a['createdAt']}'));
    return all.take(limit).toList();
  }

  // ---------- 点赞 / 评论 ----------

  Future<bool> isLiked(String momentId) async {
    final rows = await _cb.pgQuery('moment_likes',
        'moment_id=eq.$momentId&liker_sub=eq.${_cb.sub}',
        select: 'liker_sub', limit: 1);
    return rows.isNotEmpty;
  }

  /// 点赞/取消（返回操作后的 liked 状态）。
  Future<bool> toggleLike(String momentId, int currentCount) async {
    await _cb.ensureSession();
    final liked = await isLiked(momentId);
    if (liked) {
      await _cb.pgDeleteWhere('moment_likes', 'moment_id=eq.$momentId');
      await _cb.pgUpdateWhere('public_moments', 'id=eq.$momentId',
          {'likeCount': currentCount > 0 ? currentCount - 1 : 0});
      return false;
    }
    await _cb.pgInsert('moment_likes', {
      'momentId': momentId,
      'likerSub': _cb.sub!,
    });
    await _cb.pgUpdateWhere(
        'public_moments', 'id=eq.$momentId', {'likeCount': currentCount + 1});
    return true;
  }

  /// 互动通知：我的动态被谁赞/评（近 7 天，排除自己）。
  /// 返回 [{kind: like/comment, actorName, text, momentId, at}] 按时间倒序。
  Future<List<Map<String, dynamic>>> interactions() async {
    await _cb.ensureSession();
    final me = _cb.sub!;
    // 我的动态 id 集。
    final mine = await _cb.pgQuery('public_moments', 'owner_sub=eq.$me',
        select: 'id,text', limit: 100);
    if (mine.isEmpty) return const [];
    final out = <Map<String, dynamic>>[];
    final weekAgo =
        DateTime.now().subtract(const Duration(days: 7)).toIso8601String();
    for (final m in mine) {
      final mid = m['id'] as String;
      // 谁赞了。
      final likes = await _cb.pgQuery(
          'moment_likes', 'moment_id=eq.$mid&created_at=gte.$weekAgo',
          select: 'liker_sub,created_at', limit: 50);
      for (final l in likes) {
        final who = '${l['likerSub']}';
        if (who == me) continue;
        out.add({
          'kind': 'like',
          'actorName': await nameOf(who),
          'momentText': '${m['text']}'.split('\n').first,
          'momentId': mid,
          'at': l['createdAt'],
        });
      }
      // 谁评了。
      final cmts = await _cb.pgQuery(
          'moment_comments', 'moment_id=eq.$mid&created_at=gte.$weekAgo',
          select: 'author_sub,author_name,text,created_at', limit: 50);
      for (final c in cmts) {
        final who = '${c['authorSub']}';
        if (who == me) continue;
        out.add({
          'kind': 'comment',
          'actorName': '${c['authorName']}',
          'text': '${c['text']}',
          'momentText': '${m['text']}'.split('\n').first,
          'momentId': mid,
          'at': c['createdAt'],
        });
      }
    }
    out.sort((a, b) => ('${b['at']}').compareTo('${a['at']}'));
    return out.take(50).toList();
  }

  /// 删除自己的动态（校验 owner）。
  Future<void> deleteMoment(String momentId) async {
    await _cb.ensureSession();
    // 只删自己的：按 id + owner 双条件。
    await _cb.pgDeleteWhere(
        'public_moments', 'id=eq.$momentId&owner_sub=eq.${_cb.sub}');
    await _cb.pgDeleteWhere('moment_comments', 'moment_id=eq.$momentId');
    await _cb.pgDeleteWhere('moment_likes', 'moment_id=eq.$momentId');
    await _cb.pgDeleteWhere('social_images', 'moment_id=eq.$momentId');
  }

  Future<List<Map<String, dynamic>>> comments(String momentId) async {
    return _cb.pgQuery('moment_comments', 'moment_id=eq.$momentId',
        select: 'id,author_sub,author_name,text,created_at',
        order: 'created_at.asc', limit: 100);
  }

  Future<void> addComment(String momentId, String text) async {
    await _cb.ensureSession();
    await _cb.pgInsert('moment_comments', {
      'id': 'mc-${DateTime.now().microsecondsSinceEpoch}',
      'momentId': momentId,
      'authorSub': _cb.sub!,
      'authorName': await nameOf(_cb.sub!),
      'text': text,
      'createdAt': DateTime.now().toIso8601String(),
    });
    // 计数以服务端实际行为准（避免本地未加载完导致偏小）。
    final rows = await _cb.pgQuery('moment_comments',
        'moment_id=eq.$momentId&select=1', limit: 200);
    await _cb.pgUpdateWhere('public_moments', 'id=eq.$momentId',
        {'commentCount': rows.length});
  }
}
