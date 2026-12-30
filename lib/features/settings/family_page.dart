import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../app/image_store.dart';
import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/cloud/space_crypto.dart';
import '../../core/cloud/tos_defaults.dart';
import '../../core/cloud/cb_client.dart';
import '../../core/cloud/cb_space_sync.dart';
import '../../core/cloud/space_sync.dart';
import '../../core/cloud/tos_client.dart';
import '../../domain/models/cloud_space.dart';
import '../../domain/models/pet.dart';
import '../../shared/widgets/common.dart';
import 'package:go_router/go_router.dart';

/// 家庭与同步：每只宠物一个家庭——主人创建后凭「邀请码」让家人加入，
/// 共享并共同管理这只宠物的全部数据（端到端加密，无服务器）。
class FamilyPage extends ConsumerStatefulWidget {
  const FamilyPage({super.key});

  @override
  ConsumerState<FamilyPage> createState() => _FamilyPageState();
}

class _FamilyPageState extends ConsumerState<FamilyPage> {
  bool _busy = false;

  Future<T?> _run<T>(Future<T> Function() fn) async {
    setState(() => _busy = true);
    try {
      return await fn();
    } on TosException catch (e) {
      if (mounted) showAutoToast(context, e.message);
    } on SpaceAuthException catch (e) {
      if (mounted) showAutoToast(context, e.message);
    } catch (e) {
      if (mounted) showAutoToast(context, '操作失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    return null;
  }

  // ---------- 家庭密码本机记忆（主人重建邀请码用） ----------

  static const _passKey = 'familyPass';

  Future<Map<String, dynamic>> _passMap() async {
    final json = await ref.read(settingsRepoProvider).getJson(_passKey);
    return json ?? <String, dynamic>{};
  }

  Future<String?> _getPass(String code) async =>
      (await _passMap())[code] as String?;

  Future<void> _savePass(String code, String pass) async {
    final m = await _passMap();
    m[code] = pass;
    await ref.read(settingsRepoProvider).setJson(_passKey, m);
  }

  // ---------- 创建家庭 ----------

  Future<void> _createDialog(Pet pet) async {
    final identity = await ensureIdentity(ref.read);
    if (!mounted) return;
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _SingleTextDialog(
        title: '为「${pet.name}」创建家庭',
        label: '你的昵称',
        initialValue: identity.name,
        helper:
            '数据端到端加密后存入腾讯云开发（CloudBase），家人凭邀请码加入。未登录将自动以匿名身份登录。',
        confirmLabel: '创建',
      ),
    );
    if (name == null || !mounted) return;
    final identity2 = await ensureIdentity(ref.read, wantName: name);
    final pass = _randomPass();
    final recovery = await _run(() async {
      final cb = ref.read(cbClientProvider);
      await cb.ensureSession();
      return ref
          .read(cbSpaceSyncProvider)
          .createFamily(
            space: CloudSpace(
              petId: pet.id,
              code: '',
              endpoint: 'cloudbase',
              bucket: CloudBaseConfig.envId,
              role: 'manage',
              memberName: identity2.name,
              deviceId: cb.sub ?? '',
              createdAt: DateTime.now(),
            ),
            passphrase: pass,
            pet: pet,
          );
    });
    if (recovery == null || !mounted) return;
    final space = await ref.read(cloudSpaceRepoProvider).getByPet(pet.id);
    if (space != null) await _savePass(space.code, pass);
    if (space != null && mounted) {
      await _showInviteSheet(
        space,
        pass,
        recovery: recovery,
        justCreated: true,
      );
    }
  }

  static String _randomPass() {
    const chars = 'abcdefghjkmnpqrstuvwxyz23456789';
    final r = Random.secure();
    return String.fromCharCodes([
      for (var i = 0; i < 8; i++) chars.codeUnitAt(r.nextInt(chars.length)),
    ]);
  }

  // ---------- 邀请面板（主人） ----------

  Future<void> _showInviteSheet(
    CloudSpace space,
    String? pass, {
    String? recovery,
    bool justCreated = false,
  }) async {
    // 完整邀请码把家庭密码（p 字段）编进串里：没有密码时绝不生成 p 为空的
    // 邀请码（家人据此加入必然解不开云端 keyring），只留 配对码方式。
    final passText = pass ?? '';
    final invite = passText.isEmpty
        ? null
        : buildInvite(
            endpoint: space.endpoint,
            bucket: space.bucket,
            code: space.code,
            passphrase: passText,
          );
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true, // 盖住底部导航栏
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                justCreated ? '家庭已创建 🎉' : '邀请家人',
                style: AppTheme.title(context.palette.textPrimary),
              ),
              const SizedBox(height: 6),
              Text(
                '方式一：把配对码发给家人，他们在「加入家庭」粘贴即可（10 分钟内有效，一次一码）。',
                style: AppTheme.subhead(context.palette.textSecondary),
              ),
              const SizedBox(height: 14),
              if (space.endpoint == 'cloudbase')
                _PairCodeTile(
                  onGenerate: () => _run(
                    () => ref.read(cbSpaceSyncProvider).generatePairCode(space),
                  ),
                )
              else ...[
                Text(
                  '该家庭由旧版创建：请家人粘贴邀请码 + 家庭密码加入。',
                  style: AppTheme.footnote(context.palette.textTertiary),
                ),
              ],
              const SizedBox(height: 14),
              if (invite == null) ...[
                Text(
                  '本机没有记住这个家庭的密码，无法生成完整邀请码。'
                  '请用上面的 配对码邀请家人；如需复制完整邀请码，请先「修改家庭密码」重设一次。',
                  style: AppTheme.footnote(context.palette.textTertiary),
                ),
              ] else ...[
                Text(
                  '方式二（通用）：复制完整邀请码',
                  style: AppTheme.label(context.palette.textTertiary),
                ),
                const SizedBox(height: 8),
                _copyTile(
                  context,
                  '复制邀请码',
                  invite,
                  PhosphorIconsDuotone.envelopeSimple,
                ),
                if (space.endpoint != 'cloudbase') ...[
                  const SizedBox(height: 8),
                  _copyTile(
                    context,
                    '家庭密码',
                    passText,
                    PhosphorIconsDuotone.password,
                  ),
                ],
              ],
              if (recovery != null) ...[
                const SizedBox(height: 8),
                _copyTile(
                  context,
                  '恢复码（仅此一次，务必保存）',
                  recovery,
                  PhosphorIconsDuotone.shieldCheck,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  static Widget _copyTile(
    BuildContext context,
    String label,
    String value,
    IconData icon,
  ) {
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () {
        Clipboard.setData(ClipboardData(text: value));
        HapticFeedback.selectionClick();
        showAutoToast(context, '已复制');
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: context.palette.surface,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            Icon(icon, size: 20, color: context.palette.accentText),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                value.length > 40
                    ? '${value.substring(0, 24)}…${value.substring(value.length - 12)}'
                    : value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTheme.cardTitle(
                  context.palette.textPrimary,
                ).copyWith(fontFeatures: const []),
              ),
            ),
            Text('复制', style: AppTheme.footnote(context.palette.accentText)),
          ],
        ),
      ),
    );
  }

  // ---------- 凭码加入家庭 ----------

  Future<void> _joinDialog() async {
    final identity = await ensureIdentity(ref.read);
    if (!mounted) return;
    final result = await showDialog<({String invite, String name})>(
      context: context,
      builder: (_) => _JoinFamilyDialog(initialName: identity.name),
    );
    if (result == null || !mounted) return;
    final input = result.invite.trim();
    final identity2 = await ensureIdentity(ref.read, wantName: result.name);

    // 智能识别：形如 123456-ABCD-EFGH = 配对码（CloudBase）；否则按完整邀请码解析。
    final isPairCode = CbSpaceSync.normalizePairCode(input) != null;
    final petId = await _run(() async {
      final cb = ref.read(cbClientProvider);
      if (isPairCode) {
        await cb.ensureSession();
        return ref
            .read(cbSpaceSyncProvider)
            .joinByPairCode(pairCode: input, memberName: identity2.name);
      }
      final inv = parseInvite(input);
      if (inv == null) throw CbException('请输入配对码或完整邀请码（CJINV1-…）');
      if (inv.endpoint == 'cloudbase') {
        final targetEnv = CloudBaseConfig.parseEnvId(inv.bucket);
        if (targetEnv != null && targetEnv != CloudBaseConfig.envId) {
          await cb.switchEnvId(targetEnv);
          ref.invalidate(cbAuthStateProvider);
        }
        await cb.ensureSession();
        return ref
            .read(cbSpaceSyncProvider)
            .joinFamily(invite: input, memberName: identity2.name);
      }
      await cb.ensureSession();
      return ref
          .read(spaceSyncProvider)
          .joinFamily(
            invite: input,
            memberName: identity2.name,
            deviceId: identity2.id,
          );
    });
    if (petId == null || !mounted) return;
    showAutoToast(context, '已加入家庭，数据已同步到本机 🐾');
    if (!isPairCode) {
      final inv = parseInvite(input);
      if (inv != null) await _savePass(inv.code, inv.passphrase);
    }
    // 刷新宠物列表（快照已落库，让 watch petsProvider 的页面立即感知），
    // 并回到首页展示家庭宠物数据——避免用户卡在设置深层。
    ref.invalidate(petsProvider);
    await Future<void>.delayed(const Duration(milliseconds: 600));
    if (mounted) context.go('/home');
  }

  // ---------- 家庭详情 ----------

  Future<void> _familySheet(Pet pet, CloudSpace space) async {
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true, // 盖住底部导航栏
      isScrollControlled: true,
      builder: (sheetCtx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        builder: (sheetCtx, scroll) => _FamilySheet(
          scrollController: scroll,
          pet: pet,
          space: space,
          passLoader: () => _getPass(space.code),
          onInvite: (pass) => _showInviteSheet(space, pass),
          run: _run,
          savePass: (p) => _savePass(space.code, p),
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  // ---------- 构建 ----------

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final pets = ref.watch(petsProvider).valueOrNull ?? const <Pet>[];
    final spaces =
        ref.watch(cloudSpacesProvider).valueOrNull ?? const <CloudSpace>[];
    CloudSpace? spaceOf(Pet pet) {
      for (final s in spaces) {
        if (s.petId == pet.id) return s;
      }
      return null;
    }

    return PageScaffold(
      title: '家庭与同步',
      showBack: true,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          // 加入家庭
          Card(
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: _busy ? null : _joinDialog,
              child: Container(
                padding: const EdgeInsets.all(16),
                color: p.accentSoft,
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: p.accentSoft,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        PhosphorIconsDuotone.userCirclePlus,
                        size: 22,
                        color: p.accentText,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '加入家庭',
                            style: AppTheme.cardTitle(p.textPrimary),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '输入 配对码或邀请码，共同管理 TA',
                            style: AppTheme.footnote(p.textSecondary),
                          ),
                        ],
                      ),
                    ),
                    Icon(PhosphorIconsBold.caretRight, color: p.textTertiary),
                  ],
                ),
              ),
            ),
          ),
          const AppSectionHeader(
            title: '我的宠物家庭',
            icon: PhosphorIconsDuotone.house,
          ),
          for (final pet in pets)
            _FamilyCard(
              pet: pet,
              space: spaceOf(pet),
              busy: _busy,
              onCreate: () => _createDialog(pet),
              onOpen: () async {
                final s = spaceOf(pet);
                if (s != null) await _familySheet(pet, s);
              },
            ),
          const SizedBox(height: 20),
          // 旧版手动加入（兼容旧 TOS 空间；新家庭走 CloudBase 无需任何配置）
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text(
              '旧版云空间（自建 TOS）手动加入',
              style: AppTheme.footnote(p.textTertiary),
            ),
            children: [_LegacyJoin(run: _run, savePass: _savePass)],
          ),
        ],
      ),
    );
  }
}

// 配对码磁贴：大数字展示 + 复制 + 重新生成（10 分钟有效）。
class _PairCodeTile extends StatefulWidget {
  const _PairCodeTile({required this.onGenerate});

  final Future<String?> Function() onGenerate;

  @override
  State<_PairCodeTile> createState() => _PairCodeTileState();
}

class _PairCodeTileState extends State<_PairCodeTile> {
  String? _code;
  bool _busy = false;
  DateTime? _generatedAt;

  Future<void> _gen() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final code = await widget.onGenerate();
      if (mounted && code != null) {
        setState(() {
          _code = code;
          _generatedAt = DateTime.now();
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool get _expired =>
      _generatedAt != null &&
      DateTime.now().isAfter(_generatedAt!.add(const Duration(minutes: 10)));

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    if (_code == null || _expired) {
      return FilledButton.icon(
        onPressed: _busy ? null : _gen,
        icon: _busy
            ? const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(PhosphorIconsDuotone.link, size: 20),
        label: Text(_code == null ? '生成 配对码' : '已过期，重新生成'),
      );
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      decoration: BoxDecoration(
        color: p.accentSoft,
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    _code!,
                    style: AppTheme.displayNumber(
                      p.accentText,
                      size: 26,
                    ).copyWith(letterSpacing: 1),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '10 分钟内有效 · 仅可用一次',
                  style: AppTheme.footnote(p.textTertiary),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: '复制',
            onPressed: () {
              Clipboard.setData(ClipboardData(text: _code!));
              HapticFeedback.selectionClick();
              showAutoToast(context, '配对码已复制');
            },
            icon: const Icon(PhosphorIconsDuotone.copy, size: 22),
          ),
        ],
      ),
    );
  }
}

/// 单个宠物的家庭卡。
class _FamilyCard extends StatelessWidget {
  const _FamilyCard({
    required this.pet,
    required this.space,
    required this.onCreate,
    required this.onOpen,
    this.busy = false,
  });

  final Pet pet;
  final CloudSpace? space;
  final VoidCallback onCreate;
  final VoidCallback onOpen;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final has = space != null;
    final synced = space?.lastSyncAt;
    final syncText = synced == null
        ? '尚未同步'
        : '已同步 ${synced.month}/${synced.day} ${synced.hour.toString().padLeft(2, '0')}:${synced.minute.toString().padLeft(2, '0')}';
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        onTap: has ? onOpen : (busy ? null : onCreate),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: p.surface,
            borderRadius: BorderRadius.circular(AppTheme.cardRadius),
          ),
          child: Row(
            children: [
              PetAvatar(
                path: pet.avatarPath,
                speciesIcon: PhosphorIconsDuotone.pawPrint,
                size: 44,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          '${pet.name}的家',
                          style: AppTheme.cardTitle(p.textPrimary),
                        ),
                        const SizedBox(width: 8),
                        if (has)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: space!.role == 'manage'
                                  ? p.accentSoft
                                  : p.textTertiary.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              space!.familyRoleLabel,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: space!.role == 'manage'
                                    ? p.accentText
                                    : p.textSecondary,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      has ? syncText : '创建家庭，邀请家人共同记录${pet.name}的日常',
                      style: AppTheme.footnote(p.textSecondary),
                    ),
                  ],
                ),
              ),
              Icon(
                has
                    ? PhosphorIconsBold.caretRight
                    : PhosphorIconsDuotone.plus,
                color: has ? p.textTertiary : p.accentText,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 家庭详情面板：主人（邀请/成员管理/改密码/升级/退出）与成员（成员列表/退出）。
class _FamilySheet extends ConsumerStatefulWidget {
  const _FamilySheet({
    required this.scrollController,
    required this.pet,
    required this.space,
    required this.passLoader,
    required this.onInvite,
    required this.run,
    required this.savePass,
  });

  final ScrollController scrollController;
  final Pet pet;
  final CloudSpace space;
  final Future<String?> Function() passLoader;

  /// 生成邀请面板；pass 为 null 表示本机没记住密码（只展示配对码方式）。
  final void Function(String? pass) onInvite;
  final Future<T?> Function<T>(Future<T> Function() fn) run;
  final Future<void> Function(String pass) savePass;

  @override
  ConsumerState<_FamilySheet> createState() => _FamilySheetState();
}

class _FamilySheetState extends ConsumerState<_FamilySheet> {
  SpaceManifest? _manifest;
  bool _loadingManifest = true;

  CloudSpace get space => widget.space;
  bool get isOwner => space.role == 'manage';

  @override
  void initState() {
    super.initState();
    _loadManifest();
  }

  Future<void> _loadManifest() async {
    try {
      if (space.endpoint == 'cloudbase') {
        // CloudBase：成员信息在 families 表（服务端直接可读）。
        final cb = ref.read(cbClientProvider);
        final fam = await cb.pgGetByCode('families', space.code);
        if (fam != null && mounted) {
          setState(() {
            _manifest = SpaceManifest(
              code: fam['code'] as String? ?? '',
              petId: fam['petId'] as String? ?? '',
              petName: fam['petName'] as String? ?? '',
              version: fam['version'] as int? ?? 1,
              updatedAt:
                  DateTime.tryParse('${fam['updatedAt']}') ?? DateTime.now(),
              updatedBy: fam['updatedBy'] as String? ?? '',
              members: [
                for (final m in (fam['members'] as List<dynamic>? ?? const []))
                  if (m is Map<String, dynamic>)
                    SpaceMember(
                      name: m['name'] as String? ?? '',
                      role: m['role'] as String? ?? 'view',
                      deviceId: m['uid'] as String? ?? '',
                      addedAt: DateTime.tryParse('${m['addedAt']}'),
                    ),
              ],
              ownerId: fam['ownerUid'] as String? ?? '',
            );
          });
        }
      } else {
        final dataKey = await SpaceSync.loadDataKey(space.code);
        if (dataKey == null) throw SpaceAuthException('本机空间密钥丢失');
        final client = TosClient(
          endpoint: space.endpoint,
          bucket: space.bucket,
          accessKey: '',
          secretKey: '',
        );
        final m = await SpaceSync.fetchManifest(client, space.code, dataKey);
        if (mounted) setState(() => _manifest = m);
      }
    } catch (_) {}
    if (mounted) setState(() => _loadingManifest = false);
  }

  Future<void> _invite() async {
    if (space.endpoint == 'cloudbase') {
      // CloudBase：邀请面板用短码 + 长码双方式，密码不需要预验证。
      // 本机没记住密码时只走 配对码：绝不生成 p 为空的邀请码，
      // 也不把空串写回本机密码本（否则家人加入后解不开 keyring）。
      final pass = await widget.passLoader();
      if (!mounted) return;
      widget.onInvite(pass == null || pass.isEmpty ? null : pass);
      return;
    }
    var pass = await widget.passLoader();
    if (!mounted) return;
    while (true) {
      if (pass == null || pass.isEmpty) {
        pass = await _askPass();
        if (pass == null || pass.isEmpty || !mounted) return;
      }
      // 生成邀请码前先验证：密码必须能解开云端 keyring，
      // 防止拼出携带错误密码的邀请串。
      final verified = await widget.run(() async {
        final client = TosClient(
          endpoint: space.endpoint,
          bucket: space.bucket,
          accessKey: '',
          secretKey: '',
        );
        await SpaceSync.unlockKeyring(client, space.code, pass!);
      });
      if (verified != null) break;
      if (!mounted) return;
      pass = null; // 验证失败 → 重新询问
    }
    await widget.savePass(pass);
    if (mounted) widget.onInvite(pass);
  }

  Future<String?> _askPass() => showDialog<String>(
        context: context,
        builder: (_) => const _SingleTextDialog(
          title: '输入家庭密码',
          label: '创建家庭时设置的密码',
          obscure: true,
          confirmLabel: '确定',
        ),
      );

  Future<void> _kick(SpaceMember m) async {
    final sure = await showConfirmDialog(
      context,
      title: '移除成员「${m.name}」？',
      content: space.endpoint == 'cloudbase'
          ? '对方本机数据保留，但不再出现在成员列表，也无法继续同步。'
          : '对方本机数据保留，但不再出现在成员列表。\n'
              '如需彻底切断其写入权限，请在 TOS 控制台更换该 Bucket 的 AK/SK。',
      confirmLabel: '移除',
      destructive: true,
    );
    if (sure != true || _manifest == null) return;
    await widget.run(() async {
      final next = _manifest!.members
          .where(
            (x) =>
                !(x.deviceId == m.deviceId && x.deviceId.isNotEmpty) &&
                !(x.deviceId.isEmpty && x.name == m.name),
          )
          .toList();
      if (space.endpoint == 'cloudbase') {
        await ref.read(cbSpaceSyncProvider).updateMembers(space, next);
      } else {
        await ref.read(spaceSyncProvider).updateMembers(space, next);
      }
      await _loadManifest();
    });
  }

  Future<void> _changePass() async {
    String? chosenPass;
    final recovery = await widget.run(() async {
      final pass = await showDialog<String>(
        context: context,
        builder: (_) => const _SingleTextDialog(
          title: '修改家庭密码',
          label: '新密码（≥6位）',
          obscure: true,
          minLength: 6,
          confirmLabel: '确定',
        ),
      );
      if (pass == null) throw TosException('');
      chosenPass = pass;
      return space.endpoint == 'cloudbase'
          ? ref.read(cbSpaceSyncProvider).changePassphrase(space, pass)
          : ref.read(spaceSyncProvider).changePassphrase(space, pass);
    });
    if (recovery is String && chosenPass != null && mounted) {
      await widget.savePass(chosenPass!);
      widget.onInvite(chosenPass!);
    }
  }

  Future<void> _upgrade() async {
    await widget.run(() => ref.read(spaceSyncProvider).upgradeToFamily(space));
    await _loadManifest();
    if (mounted) showAutoToast(context, '已升级为家庭，现在可以邀请家人了 🎉');
  }

  Future<void> _leave() async {
    final sure = await showConfirmDialog(
      context,
      title: isOwner ? '退出「${widget.pet.name}的家」？' : '退出家庭？',
      content: isOwner
          ? '仅本机退出：云端密文与家庭密钥都会保留，其他家人仍可继续同步；'
              '本机不再自动同步这个家庭的数据。\n'
              '如需彻底解散，请到腾讯云开发控制台删除该家庭在 families / keyrings '
              '等集合中的数据（删除后家人也将无法再同步）。'
          : '仅本机退出：本机数据保留，只是停止与该家庭的同步；'
              '云端数据与家庭密钥不受影响，其他家人仍可正常同步。',
      confirmLabel: '退出',
      destructive: true,
    );
    if (sure != true) return;
    await widget.run(
      () => space.endpoint == 'cloudbase'
          ? ref.read(cbSpaceSyncProvider).leaveSpace(space)
          : ref.read(spaceSyncProvider).leaveSpace(space),
    );
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final legacy = isOwner && (_manifest?.ownerId.isEmpty ?? true);
    return ListView(
      controller: widget.scrollController,
      padding: const EdgeInsets.fromLTRB(24, 4, 24, 24),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '${widget.pet.name}的家',
                style: AppTheme.title(p.textPrimary),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: isOwner
                    ? p.accentSoft
                    : p.textTertiary.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                space.familyRoleLabel,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: isOwner ? p.accentText : p.textSecondary,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (legacy)
          _actionTile(
            icon: PhosphorIconsDuotone.arrowSquareOut,
            title: '升级为家庭',
            subtitle: '旧版空间：升级后家人凭邀请码即可加入',
            onTap: _upgrade,
          ),
        if (isOwner) ...[
          _actionTile(
            icon: PhosphorIconsDuotone.userCirclePlus,
            title: '邀请家人',
            subtitle: space.endpoint == 'cloudbase'
                ? '生成 配对码或复制邀请码'
                : '复制邀请码发给家人',
            onTap: _invite,
          ),
          _actionTile(
            icon: PhosphorIconsDuotone.password,
            title: '修改家庭密码',
            subtitle: '修改后需把新邀请码重新发给家人',
            onTap: _changePass,
          ),
        ],
        const AppSectionHeader(
          title: '成员',
          icon: PhosphorIconsDuotone.usersThree,
          padding: EdgeInsets.fromLTRB(4, 12, 4, 8),
        ),
        if (_loadingManifest)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Center(
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          )
        else if (_manifest == null)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              '成员列表加载失败，下拉重试',
              style: AppTheme.footnote(p.textTertiary),
            ),
          )
        else
          GroupedCard(
            dividerIndent: 56,
            children: [
              for (var i = 0; i < _manifest!.members.length; i++)
                ListTile(
                  leading: CircleAvatar(
                    radius: 17,
                    backgroundColor: _memberTint(p, i).withValues(alpha: 0.16),
                    child: Text(
                      _manifest!.members[i].name.isNotEmpty
                          ? _manifest!.members[i].name.substring(0, 1)
                          : '?',
                      style: TextStyle(
                        color: _memberTint(p, i),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  title: Text(
                    _manifest!.members[i].name,
                    style: AppTheme.cardTitle(p.textPrimary),
                  ),
                  subtitle: Text(
                    _manifest!.members[i].roleLabel,
                    style: AppTheme.footnote(p.textSecondary),
                  ),
                  trailing: isOwner && !_isSelf(_manifest!.members[i])
                      ? IconButton(
                          icon: Icon(
                            PhosphorIconsDuotone.minusCircle,
                            size: 20,
                            color: p.danger,
                          ),
                          tooltip: '移除',
                          onPressed: () => _kick(_manifest!.members[i]),
                        )
                      : (_isSelf(_manifest!.members[i])
                          ? Text(
                              '我',
                              style: AppTheme.footnote(p.textTertiary),
                            )
                          : null),
                ),
            ],
          ),
        const AppSectionHeader(
          title: '高级',
          icon: PhosphorIconsDuotone.slidersHorizontal,
          padding: EdgeInsets.fromLTRB(4, 16, 4, 8),
        ),
        GroupedCard(
          dividerIndent: 16,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
          children: [
            _metaRow('家庭码', space.code),
            if (space.endpoint == 'cloudbase')
              _metaRow('云服务', '腾讯云开发（端到端加密）')
            else ...[
              _metaRow('Bucket', '${space.bucket} @ ${space.endpoint}'),
              if (space.accessKey.isNotEmpty)
                _metaRow(
                  '写入密钥',
                  '${space.accessKey.substring(0, 4)}****（家人共享）',
                ),
            ],
          ],
        ),
        const SizedBox(height: 20),
        OutlinedButton.icon(
          onPressed: _leave,
          icon: const Icon(PhosphorIconsDuotone.signOut, size: 20),
          label: const Text('退出家庭'),
          style: OutlinedButton.styleFrom(
            foregroundColor: p.danger,
            side: BorderSide(color: p.danger.withValues(alpha: 0.4)),
          ),
        ),
      ],
    );
  }

  Color _memberTint(ChongjiPalette p, int i) => switch (i % 4) {
    0 => p.success,
    1 => p.goldText,
    2 => p.info,
    _ => p.accentText,
  };

  bool _isSelf(SpaceMember m) =>
      (m.deviceId.isNotEmpty && m.deviceId == space.deviceId) ||
      (m.deviceId.isEmpty && m.name == space.memberName);

  Widget _metaRow(String k, String v) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 64,
          child: Text(
            k,
            style: AppTheme.footnote(context.palette.textTertiary),
          ),
        ),
        Expanded(
          child: Text(
            v,
            style: AppTheme.footnote(context.palette.textSecondary),
          ),
        ),
      ],
    ),
  );

  Widget _actionTile({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          color: context.palette.accentSoft,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            Icon(icon, size: 20, color: context.palette.accentText),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: AppTheme.cardTitle(context.palette.textPrimary),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: AppTheme.footnote(context.palette.textSecondary),
                  ),
                ],
              ),
            ),
            Icon(
              PhosphorIconsBold.caretRight,
              color: context.palette.textTertiary,
            ),
          ],
        ),
      ),
    ),
  );
}

/// 旧版手动加入（endpoint/bucket/AK/SK/暗号/密码 全手填）。
class _LegacyJoin extends ConsumerStatefulWidget {
  const _LegacyJoin({required this.run, required this.savePass});

  final Future<T?> Function<T>(Future<T> Function() fn) run;
  final Future<void> Function(String code, String pass) savePass;

  @override
  ConsumerState<_LegacyJoin> createState() => _LegacyJoinState();
}

class _LegacyJoinState extends ConsumerState<_LegacyJoin> {
  final _c = List.generate(7, (_) => TextEditingController());
  var _role = 'edit';

  @override
  void initState() {
    super.initState();
    _c[0].text = TosDefaults.endpoint;
    _c[1].text = TosDefaults.bucket;
  }

  @override
  void dispose() {
    for (final x in _c) {
      x.dispose();
    }
    super.dispose();
  }

  Future<void> _join() async {
    final petId = await widget.run(
      () => ref
          .read(spaceSyncProvider)
          .joinSpace(
            endpoint: _c[0].text.trim(),
            bucket: _c[1].text.trim(),
            code: _c[2].text.trim(),
            passphrase: _c[5].text,
            memberName: _c[6].text.trim().isEmpty ? '我' : _c[6].text.trim(),
            role: _role,
            accessKey: _c[3].text.trim(),
            secretKey: _c[4].text.trim(),
          ),
    );
    if (petId == null || !mounted) return;
    showAutoToast(context, '已加入，数据已同步到本机 ✅');
    await widget.savePass(_c[2].text.trim(), _c[5].text);
  }

  @override
  Widget build(BuildContext context) {
    const labels = [
      'S3 兼容 Endpoint',
      'Bucket 名',
      '空间暗号（CJ-…）',
      'AccessKey（可写角色）',
      'SecretKey',
      '空间密码',
      '你的昵称',
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < labels.length; i++) ...[
            TextField(
              controller: _c[i],
              obscureText: i >= 3 && i <= 5,
              decoration: InputDecoration(labelText: labels[i]),
            ),
            const SizedBox(height: 8),
          ],
          Wrap(
            spacing: 8,
            children: [
              for (final r in const [('edit', '编辑'), ('view', '查看')])
                SelectChip(
                  r.$2,
                  selected: _role == r.$1,
                  onSelected: (_) => setState(() => _role = r.$1),
                ),
            ],
          ),
          const SizedBox(height: 8),
          FilledButton(onPressed: _join, child: const Text('加入')),
        ],
      ),
    );
  }
}

class _SingleTextDialog extends StatefulWidget {
  const _SingleTextDialog({
    required this.title,
    required this.label,
    required this.confirmLabel,
    this.initialValue = '',
    this.helper,
    this.obscure = false,
    this.minLength = 0,
  });

  final String title;
  final String label;
  final String confirmLabel;
  final String initialValue;
  final String? helper;
  final bool obscure;
  final int minLength;

  @override
  State<_SingleTextDialog> createState() => _SingleTextDialogState();
}

class _SingleTextDialogState extends State<_SingleTextDialog> {
  late final TextEditingController _ctl;

  @override
  void initState() {
    super.initState();
    _ctl = TextEditingController(text: widget.initialValue);
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _ctl,
            obscureText: widget.obscure,
            autofocus: true,
            decoration: InputDecoration(labelText: widget.label),
          ),
          if (widget.helper != null) ...[
            const SizedBox(height: 6),
            Text(
              widget.helper!,
              style: AppTheme.footnote(context.palette.textTertiary),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () {
            final v = _ctl.text.trim();
            if (widget.minLength > 0 && v.length < widget.minLength) return;
            Navigator.pop(context, v);
          },
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}

class _JoinFamilyDialog extends StatefulWidget {
  const _JoinFamilyDialog({required this.initialName});

  final String initialName;

  @override
  State<_JoinFamilyDialog> createState() => _JoinFamilyDialogState();
}

class _JoinFamilyDialogState extends State<_JoinFamilyDialog> {
  final _inviteCtl = TextEditingController();
  late final TextEditingController _nameCtl;

  @override
  void initState() {
    super.initState();
    _nameCtl = TextEditingController(text: widget.initialName);
  }

  @override
  void dispose() {
    _inviteCtl.dispose();
    _nameCtl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('加入家庭'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _inviteCtl,
            maxLines: 3,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: '配对码 或 完整邀请码（CJINV1-…）',
              hintText: '向宠物主人索取',
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _nameCtl,
            decoration: const InputDecoration(labelText: '你的昵称'),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(
            context,
            (invite: _inviteCtl.text.trim(), name: _nameCtl.text),
          ),
          child: const Text('加入'),
        ),
      ],
    );
  }
}
