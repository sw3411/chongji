import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'dart:io';
import 'cb_client.dart';

/// 云端时间列是 timestamptz：带时区写入，读出时转回本地时间给界面。
String _nowUtc() => DateTime.now().toUtc().toIso8601String();

List<Map<String, dynamic>> _localTimes(List<Map<String, dynamic>> rows) => [
      for (final r in rows)
        {
          ...r,
          if (DateTime.tryParse('${r['createdAt']}') case final t?)
            'createdAt': t.toLocal().toIso8601String(),
        },
    ];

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
      // phone 列有唯一约束：没绑手机的用户必须写 null，写空串会互相冲突。
      'phone': phone.isEmpty ? null : phone,
      'name': name,
      'updatedAt': _nowUtc(),
    });
  }

  /// 按手机号查用户（加好友用）。
  Future<Map<String, dynamic>?> findByPhone(String phone) async {
    final phoneArg = (phone.startsWith('+') ? phone : '+86$phone').replaceAll(
      ' ',
      '',
    );
    try {
      final rows =
          await _cb.pgRpc('chongji_find_user', {'p_phone': phoneArg});
      return rows.isEmpty ? null : rows.first;
    } on CbException catch (e) {
      if (e.code != CbClient.rpcMissingCode) rethrow;
    }
    final rows = await _cb.pgQuery(
      'users',
      'phone=eq.$phoneArg',
      select: 'sub,name,phone',
      limit: 1,
    );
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
    // 已有任一方向的好友关系？——PostgREST 的 or= 只能出现一次，
    // 两个 or= 参数时后者会被丢弃（曾经漏掉反方向申请）。正确写法是
    // 一个 or，里面并列两个 and。
    final either = await _cb.pgQuery(
      'friendships',
      'or=(and(requester_sub.eq.$me,addressee_sub.eq.$targetSub),'
          'and(requester_sub.eq.$targetSub,addressee_sub.eq.$me))',
      limit: 5,
    );
    for (final r in either) {
      if (r['status'] == 'accepted') return '你们已经是好友';
      if (r['status'] == 'pending') return '已有待处理的好友申请';
    }
    // 同一对用户只能有一行：之前被拒绝过的要先清掉，否则永远加不上。
    for (final r in either) {
      await _cb.pgDeleteWhere('friendships', 'id=eq.${r['id']}');
    }
    await _cb.pgInsert('friendships', {
      'id': 'fs-${DateTime.now().microsecondsSinceEpoch}',
      'requesterSub': me,
      'addresseeSub': targetSub,
      'status': 'pending',
      'createdAt': _nowUtc(),
    });
    return null;
  }

  /// 我收到的好友申请。
  Future<List<Map<String, dynamic>>> pendingRequests() async {
    await _cb.ensureSession();
    // ⚠️ 只能 select 真实存在的列：friendships 建表里没有 requester_name
    // （名字由上层 nameOf(requester_sub) 补），带上它 PostgREST 会 400
    // "column friendships.requester_name does not exist"。
    return _localTimes(await _cb.pgQuery(
      'friendships',
      'addressee_sub=eq.${_cb.sub}&status=eq.pending',
      select: 'id,requester_sub,status,created_at',
      order: 'created_at.desc',
      limit: 50,
    ));
  }

  static const _defaultName = '宠友';

  Future<String> nameOf(String sub) async =>
      (await namesOf([sub]))[sub] ?? _defaultName;

  /// 批量取昵称（没填昵称的用打码手机号代替）。
  Future<Map<String, String>> namesOf(Iterable<String> subs) async {
    final ids = subs.toSet().toList();
    final out = <String, String>{};
    for (var i = 0; i < ids.length; i += 50) {
      final part = ids.skip(i).take(50).toList();
      List<Map<String, dynamic>> rows;
      try {
        rows = await _cb.pgRpc('chongji_user_names', {'p_subs': part});
      } on CbException catch (e) {
        if (e.code != CbClient.rpcMissingCode) rethrow;
        rows = await _cb.pgQuery(
          'users',
          'sub=in.(${part.join(',')})',
          select: 'sub,name,phone',
          limit: part.length,
        );
      }
      for (final r in rows) {
        final name = '${r['name'] ?? ''}'.trim();
        final tail = '${r['phone'] ?? ''}';
        out['${r['sub']}'] = name.isNotEmpty
            ? name
            : tail.length >= 4
                ? '尾号 ${tail.substring(tail.length - 4)}'
                : _defaultName;
      }
    }
    return out;
  }

  /// 接受 / 拒绝申请。
  Future<void> handleRequest(String friendshipId, bool accept) async {
    await _cb.ensureSession();
    // 只有收到申请的人能处理。
    await _cb.pgUpdateWhere('friendships',
        'id=eq.$friendshipId&addressee_sub=eq.${_cb.sub}', {
      'status': accept ? 'accepted' : 'rejected',
      'handledAt': _nowUtc(),
    });
  }

  /// 我的好友列表（双向 accepted）。
  Future<List<Map<String, dynamic>>> friends() async {
    await _cb.ensureSession();
    final me = _cb.sub!;
    final out = <Map<String, dynamic>>[];
    final rows = await _cb.pgQuery(
      'friendships',
      'status=eq.accepted&or=(requester_sub.eq.$me,addressee_sub.eq.$me)',
      select: 'requester_sub,addressee_sub',
      limit: 200,
    );
    for (final r in rows) {
      final req = r['requesterSub'] as String;
      final addr = r['addresseeSub'] as String;
      if (req == me) {
        out.add({'sub': addr});
      } else if (addr == me) {
        out.add({'sub': req});
      }
    }
    final names = await namesOf(out.map((f) => f['sub'] as String));
    for (final f in out) {
      f['name'] = names[f['sub']] ?? _defaultName;
    }
    return out;
  }

  /// 好友 sub 列表（feed 过滤用，不需要名字）。
  Future<Set<String>> friendSubs() async {
    await _cb.ensureSession();
    final me = _cb.sub!;
    final rows = await _cb.pgQuery(
      'friendships',
      'status=eq.accepted&or=(requester_sub.eq.$me,addressee_sub.eq.$me)',
      select: 'requester_sub,addressee_sub',
      limit: 200,
    );
    return {
      for (final r in rows)
        '${r['requesterSub'] == me ? r['addresseeSub'] : r['requesterSub']}',
    };
  }

  Future<bool> _isFriend(String sub) async {
    final me = _cb.sub!;
    final rows = await _cb.pgQuery(
      'friendships',
      'status=eq.accepted&or=(and(requester_sub.eq.$me,addressee_sub.eq.$sub),'
          'and(requester_sub.eq.$sub,addressee_sub.eq.$me))',
      select: 'id',
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  // ---------- 公开时刻 ----------

  /// 发布动态（带图片）：图片 base64 入 social_images 表（与家庭图同模式，
  /// 但明文——社交层用户主动公开）。图片与动态用 momentId 关联，feed 按需拉取。
  /// 返回云端动态 id（供调用方记录关联、后续撤回）。
  Future<String> publishMomentWithImages({
    required String text,
    required List<String> localImagePaths,
    required String petName,
    required String visibility,
  }) async {
    await upsertMyProfile();
    // 先建动态拿 id，再挂图。
    final momentId = 'pm-${DateTime.now().microsecondsSinceEpoch}';
    await _cb.pgInsert('public_moments', {
      'id': momentId,
      'ownerSub': _cb.sub!,
      'ownerName': await nameOf(_cb.sub!),
      'petName': petName,
      'text': text,
      'imageUrls': <String>[],
      'visibility': visibility,
      'createdAt': _nowUtc(),
    });
    var idx = 0;
    for (final path in localImagePaths.take(3)) {
      try {
        // 发布前压缩：长边 1080 / 质量 82——原图 2-5MB → 150-300KB。
        // 压缩失败回退原图（>4MB 则跳过该图）。
        Uint8List bytes;
        try {
          bytes =
              await FlutterImageCompress.compressWithFile(
                path,
                minWidth: 1080,
                minHeight: 1080,
                quality: 82,
              ) ??
              await File(path).readAsBytes();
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
    return momentId;
  }

  /// 更新已发布动态的文本 / 宠物名 / 可见范围（PATCH）。
  ///
  /// 必须同时带 owner_sub 条件：PostgREST 的 PATCH 对 0 行也返回 204，
  /// 只按 id 更新时无法确认改到的是不是自己的动态。
  /// 返回是否真的改到（动态已在别处删掉时为 false）。
  Future<bool> updateMoment(
    String momentId, {
    String? text,
    String? petName,
    String? visibility,
  }) async {
    await _cb.ensureSession();
    final fields = <String, dynamic>{
      if (text != null) 'text': text,
      if (petName != null) 'petName': petName,
      if (visibility != null) 'visibility': visibility,
    };
    if (fields.isEmpty) return true;
    return _cb.pgCompareAndSet(
      'public_moments',
      'id=eq.$momentId&owner_sub=eq.${_cb.sub}',
      fields,
      returning: 'id',
    );
  }

  /// 拉某条动态的图片（base64 列表，按 idx 排序）。
  Future<List<String>> imagesOf(String momentId) async {
    // select 走参数（不要塞进 filter 里：pgQuery 本身就会带一个 select=，
    // 重复参数谁生效取决于服务端实现）。
    final rows = await _cb.pgQuery(
      'social_images',
      'moment_id=eq.$momentId',
      select: 'bytes',
      order: 'idx.asc',
      limit: 10,
    );
    return rows.map((r) => '${r['bytes']}').toList();
  }

  /// 某用户的动态主页：本人看全部，好友看「朋友 + 全网」，陌生人只看「全网」。
  Future<List<Map<String, dynamic>>> momentsOf(
    String ownerSub, {
    int limit = 50,
    int offset = 0,
  }) async {
    await _cb.ensureSession();
    final scope = ownerSub == _cb.sub
        ? ''
        : await _isFriend(ownerSub)
            ? '&visibility=in.(friends,public)'
            : '&visibility=eq.public';
    return _localTimes(await _cb.pgQuery(
      'public_moments',
      'owner_sub=eq.$ownerSub$scope',
      select: _feedFields,
      order: 'created_at.desc',
      limit: limit,
      offset: offset,
    ));
  }

  /// feed 统一字段（momentsOf / feed 共用，避免两处漂移）。
  static const _feedFields =
      'id,owner_sub,owner_name,pet_name,text,'
      'image_urls,visibility,like_count,comment_count,created_at';

  /// 拉动态：scope=friends（好友+自己）/ public（全部公开）。
  Future<List<Map<String, dynamic>>> feed(
    String scope, {
    int limit = 30,
    int offset = 0,
  }) async {
    await _cb.ensureSession();
    if (scope == 'public') {
      return _localTimes(await _cb.pgQuery(
        'public_moments',
        'visibility=eq.public',
        select: _feedFields,
        order: 'created_at.desc',
        limit: limit,
        offset: offset,
      ));
    }
    final subs = await friendSubs();
    subs.add(_cb.sub!);
    // friends 可见 = visibility in (friends, public) 且作者在好友集内。
    // 旧实现是把两种可见范围的全量拉回来再在本地过滤：无关用户的行会
    // 先吃掉 limit 配额，好友内容反而可能缺失。改成服务端过滤。
    return _localTimes(await _cb.pgQuery(
      'public_moments',
      'visibility=in.(friends,public)&owner_sub=in.(${subs.join(',')})',
      select: _feedFields,
      order: 'created_at.desc',
      limit: limit,
      offset: offset,
    ));
  }

  // ---------- 点赞 / 评论 ----------

  Future<bool> isLiked(String momentId) async {
    final rows = await _cb.pgQuery(
      'moment_likes',
      'moment_id=eq.$momentId&liker_sub=eq.${_cb.sub}',
      select: 'liker_sub',
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  /// 点赞/取消（返回操作后的 liked 状态）。
  Future<bool> toggleLike(String momentId, int currentCount) async {
    await _cb.ensureSession();
    final liked = await isLiked(momentId);
    if (liked) {
      // 必须带 liker_sub：moment_likes 主键是 (moment_id, liker_sub)，
      // 只按 moment_id 删会把这条动态上**所有人**的赞一起清掉。
      await _cb.pgDeleteWhere(
        'moment_likes',
        'moment_id=eq.$momentId&liker_sub=eq.${_cb.sub}',
      );
      await _cb.pgUpdateWhere('public_moments', 'id=eq.$momentId', {
        'likeCount': currentCount > 0 ? currentCount - 1 : 0,
      });
      return false;
    }
    await _cb.pgInsert('moment_likes', {
      'momentId': momentId,
      'likerSub': _cb.sub!,
    });
    await _cb.pgUpdateWhere('public_moments', 'id=eq.$momentId', {
      'likeCount': currentCount + 1,
    });
    return true;
  }

  /// 互动通知：我的动态被谁赞/评（近 7 天，排除自己）。
  /// 返回 [{kind: like/comment, actorName, text, momentId, at}] 按时间倒序。
  Future<List<Map<String, dynamic>>> interactions() async {
    await _cb.ensureSession();
    final me = _cb.sub!;
    // 我的动态 id 集。
    final mine = await _cb.pgQuery(
      'public_moments',
      'owner_sub=eq.$me',
      select: 'id,text',
      order: 'created_at.desc',
      limit: 100,
    );
    if (mine.isEmpty) return const [];
    final weekAgo = DateTime.now()
        .subtract(const Duration(days: 7))
        .toUtc()
        .toIso8601String();
    final titles = {
      for (final m in mine) '${m['id']}': '${m['text']}'.split('\n').first,
    };
    // 一次查完全部动态，而不是每条动态各查两次。
    final where = 'moment_id=in.(${titles.keys.join(',')})'
        '&created_at=gte.$weekAgo';
    final (likes, cmts) = await (
      _cb.pgQuery('moment_likes', '$where&liker_sub=neq.$me',
          select: 'moment_id,liker_sub,created_at',
          order: 'created_at.desc',
          limit: 50),
      _cb.pgQuery('moment_comments', '$where&author_sub=neq.$me',
          select: 'moment_id,author_sub,author_name,text,created_at',
          order: 'created_at.desc',
          limit: 50),
    ).wait;
    final names = await namesOf(likes.map((l) => '${l['likerSub']}'));
    final out = <Map<String, dynamic>>[
      for (final l in _localTimes(likes))
        {
          'kind': 'like',
          'actorName': names['${l['likerSub']}'] ?? _defaultName,
          'momentText': titles['${l['momentId']}'] ?? '',
          'momentId': l['momentId'],
          'at': l['createdAt'],
        },
      for (final c in _localTimes(cmts))
        {
          'kind': 'comment',
          'actorName': '${c['authorName']}',
          'text': '${c['text']}',
          'momentText': titles['${c['momentId']}'] ?? '',
          'momentId': c['momentId'],
          'at': c['createdAt'],
        },
    ];
    out.sort((a, b) => ('${b['at']}').compareTo('${a['at']}'));
    return out.take(50).toList();
  }

  /// 删除自己的动态（校验 owner）。
  ///
  /// 归属必须先查：PostgREST 的 DELETE 对 0 行也是 204，用「id + owner」
  /// 双条件删时无法从结果判断是否删到了——若直接接着删评论/点赞，非本人
  /// 调用会把别人动态下的互动清空而动态本身还在。
  Future<void> deleteMoment(String momentId) async {
    await _cb.ensureSession();
    final me = _cb.sub!;
    final rows = await _cb.pgQuery(
      'public_moments',
      'id=eq.$momentId',
      select: 'owner_sub',
      limit: 1,
    );
    if (rows.isEmpty) return; // 已不存在（他端已删），幂等返回
    if ('${rows.first['ownerSub']}' != me) {
      throw CbException('只能删除自己发布的动态');
    }
    await _cb.pgDeleteWhere(
      'public_moments',
      'id=eq.$momentId&owner_sub=eq.$me',
    );
    await _cb.pgDeleteWhere('moment_comments', 'moment_id=eq.$momentId');
    await _cb.pgDeleteWhere('moment_likes', 'moment_id=eq.$momentId');
    await _cb.pgDeleteWhere('social_images', 'moment_id=eq.$momentId');
  }

  Future<List<Map<String, dynamic>>> comments(String momentId) async {
    return _localTimes(await _cb.pgQuery(
      'moment_comments',
      'moment_id=eq.$momentId',
      select: 'id,author_sub,author_name,text,created_at',
      order: 'created_at.asc',
      limit: 100,
    ));
  }

  Future<void> addComment(String momentId, String text) async {
    await _cb.ensureSession();
    await _cb.pgInsert('moment_comments', {
      'id': 'mc-${DateTime.now().microsecondsSinceEpoch}',
      'momentId': momentId,
      'authorSub': _cb.sub!,
      'authorName': await nameOf(_cb.sub!),
      'text': text,
      'createdAt': _nowUtc(),
    });
    // 计数以服务端实际行为准（避免本地未加载完导致偏小）。
    final rows = await _cb.pgQuery(
      'moment_comments',
      'moment_id=eq.$momentId',
      select: 'id',
      limit: 200,
    );
    await _cb.pgUpdateWhere('public_moments', 'id=eq.$momentId', {
      'commentCount': rows.length,
    });
  }
}
