import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/cloud/cb_client.dart';
import '../../shared/widgets/common.dart';

/// 云服务账号页：登录状态 / 匿名登录 / 手机验证码登录 / 登出。
///
/// 身份用途：家庭同步的成员标识 + 写入鉴权。匿名即可用（设备一号），
/// 绑定手机号后可跨设备找回身份。
class CloudAccountPage extends ConsumerStatefulWidget {
  const CloudAccountPage({super.key});

  @override
  ConsumerState<CloudAccountPage> createState() => _CloudAccountPageState();
}

class _CloudAccountPageState extends ConsumerState<CloudAccountPage> {
  bool _busy = false;
  Map<String, dynamic>? _profile;
  String? _verificationId; // 发码返回的验证会话 id，提交时回传
  String? _phoneOfCode; // 发码时的手机号（提交时校验未变更）
  final _phoneCtl = TextEditingController();
  final _codeCtl = TextEditingController();
  int _countdown = 0;

  /// 云环境整体不可用（402 ENV_ISOLATED：套餐到期/欠费）。
  /// 这与「登录态过期」是两回事，UI 必须分开说。
  bool _serviceDown = false;

  CbClient get _cb => ref.read(cbClientProvider);

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  Future<void> _loadProfile() async {
    if (!_cb.isLoggedIn) return;
    setState(() => _busy = true);
    try {
      final p = await _cb.profile();
      if (mounted) {
        setState(() {
          _profile = p;
          _serviceDown = false;
        });
      }
    } on CbException catch (e) {
      // 环境到期/欠费隔离：不是登录态问题，别清会话，只提示服务不可用。
      if (e.envIsolated) {
        if (mounted) setState(() => _serviceDown = true);
        return;
      }
      // 会话已被服务端吊销（401）：清本地态，回到未登录（下次操作会自动重匿名）。
      if (e.code == 'unauthorized') {
        await _cb.clearSession();
        if (mounted) setState(() => _profile = null);
      } // 其余错误静默：显示通用已登录态
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _run(Future<void> Function() fn) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await fn();
    } on CbException catch (e) {
      if (e.envIsolated && mounted) setState(() => _serviceDown = true);
      if (mounted) showAutoToast(context, e.message);
    } catch (e) {
      if (mounted) showAutoToast(context, '操作失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ---------- 匿名登录 ----------

  Future<void> _signInAnon() => _run(() async {
        await _cb.ensureSession();
        await _loadProfile();
        if (mounted) showAutoToast(context, '已登录（本机身份）');
      });

  // ---------- 手机验证码 ----------

  Future<void> _sendCode() => _run(() async {
        final phone = _phoneCtl.text.trim();
        if (phone.length != 11) {
          showAutoToast(context, '请输入 11 位手机号');
          return;
        }
        // 暂存 verification_id + 发码手机号（提交时校验）。
        _verificationId = await _cb.sendSmsCode(phone);
        _phoneOfCode = phone;
        if (!mounted) return;
        setState(() {
          _countdown = 60;
        });
        showAutoToast(context, '验证码已发送');
        // 倒计时。
        Future.doWhile(() async {
          await Future<void>.delayed(const Duration(seconds: 1));
          if (!mounted) return false;
          setState(() => _countdown--);
          return _countdown > 0;
        });
      });

  Future<void> _signInPhone() => _run(() async {
        final phone = _phoneCtl.text.trim();
        final code = _codeCtl.text.trim();
        if (phone.length != 11 || code.length < 4) {
          showAutoToast(context, '请填手机号和验证码');
          return;
        }
        if (_verificationId == null) {
          showAutoToast(context, '请先获取验证码');
          return;
        }
        if (_phoneOfCode != null && phone != _phoneOfCode) {
          showAutoToast(context, '手机号已修改，请重新获取验证码');
          return;
        }
        try {
          await _cb.signInWithPhoneCode(_verificationId!, code, phone);
        } on CbException catch (e) {
          // 验证码过期/失效：清掉旧 vid，提示重发（下次点登录会引导先获取）。
          if (e.code == 'verification_stale') {
            _verificationId = null;
            _phoneOfCode = null;
          }
          rethrow;
        }
        await _loadProfile();
        if (mounted) showAutoToast(context, '登录成功 🎉');
      });

  Future<void> _signOut() async {
    final ok = await showConfirmDialog(
      context,
      title: '确定退出云服务账号？',
      content: '本机宠物数据保留，之后可重新登录同步或查看社交动态。',
      confirmLabel: '退出登录',
      destructive: true,
    );
    if (ok != true || !mounted) return;
    await _run(() async {
      await _cb.signOut();
      if (mounted) {
        setState(() {
          _profile = null;
          _verificationId = null;
          _phoneOfCode = null;
        });
        showAutoToast(context, '已登出');
      }
    });
  }

  @override
  void dispose() {
    _phoneCtl.dispose();
    _codeCtl.dispose();
    super.dispose();
  }

  Widget _buildPhoneVerificationForm({required String submitLabel}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _phoneCtl,
          keyboardType: TextInputType.phone,
          maxLength: 11,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: const InputDecoration(
            labelText: '手机号',
            hintText: '11 位手机号',
            counterText: '',
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _codeCtl,
                keyboardType: TextInputType.number,
                maxLength: 8,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(
                  labelText: '验证码',
                  counterText: '',
                ),
              ),
            ),
            const SizedBox(width: 10),
            OutlinedButton(
              onPressed: _busy || _countdown > 0 ? null : _sendCode,
              child: Text(_countdown > 0 ? '$_countdown s' : '获取验证码'),
            ),
          ],
        ),
        const SizedBox(height: 14),
        FilledButton.icon(
          onPressed: _busy ? null : _signInPhone,
          icon: const Icon(PhosphorIconsDuotone.phone, size: 20),
          label: Text(submitLabel),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final logged = _cb.isLoggedIn;
    final phone = _profile?['phone_number'] as String?;
    final hasPhone = phone != null && phone.isNotEmpty;

    return PageScaffold(
      title: '云服务账号',
      showBack: true,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          // 状态卡。
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Row(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: logged ? p.accentSoft : p.surfaceAlt,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      logged
                          ? PhosphorIconsDuotone.checkCircle
                          : PhosphorIconsDuotone.userCircle,
                      size: 26,
                      color: logged ? p.accentText : p.textTertiary,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _busy
                              ? '检查登录状态…'
                              : logged
                                  ? (hasPhone
                                      ? '已登录 · ${_maskPhone(phone)}'
                                      : '已登录（本机匿名身份）')
                                  : '未登录',
                          style: AppTheme.cardTitle(p.textPrimary),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          logged
                              ? (hasPhone ? '手机号身份，可跨设备找回' : '绑定手机号后可跨设备使用')
                              : '家庭同步需要登录，匿名即可',
                          style: AppTheme.footnote(p.textSecondary),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          // 服务端整体不可用（环境隔离）：置顶说明 + 重试。
          if (_serviceDown) ...[
            StatusBanner(
              tone: StatusBannerTone.danger,
              message: '云服务暂时不可用：环境已到期或被隔离（服务端 402）。'
                  '登录与家庭同步都会失败，本机数据不受影响。'
                  '请到腾讯云开发控制台为环境续费后重试。',
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: _busy
                  ? null
                  : () => _cb.isLoggedIn ? _loadProfile() : _signInAnon(),
              icon: const Icon(PhosphorIconsDuotone.arrowsClockwise, size: 18),
              label: const Text('重试连接'),
            ),
            const SizedBox(height: 16),
          ],

          if (!logged) ...[
            Text('快速开始', style: AppTheme.label(p.textTertiary)),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: _busy ? null : _signInAnon,
              icon: const Icon(PhosphorIconsDuotone.lightning, size: 20),
              label: const Text('本机匿名登录（无需手机号）'),
            ),
            const SizedBox(height: 20),
            Text('手机号登录 / 绑定', style: AppTheme.label(p.textTertiary)),
            const SizedBox(height: 8),
            _buildPhoneVerificationForm(submitLabel: '登录 / 注册'),
          ],

          if (logged) ...[
            if (!hasPhone) ...[
              Text(
                '绑定手机号（可跨设备找回身份）',
                style: AppTheme.label(p.textTertiary),
              ),
              const SizedBox(height: 8),
              _buildPhoneVerificationForm(submitLabel: '绑定'),
              const SizedBox(height: 20),
            ],
            OutlinedButton.icon(
              onPressed: _busy ? null : _signOut,
              icon: Icon(
                PhosphorIconsDuotone.signOut,
                size: 20,
                color: p.danger,
              ),
              label: Text('登出', style: TextStyle(color: p.danger)),
              style: OutlinedButton.styleFrom(
                side: BorderSide(color: p.danger.withValues(alpha: 0.4)),
              ),
            ),
          ],

          const SizedBox(height: 24),
          StatusBanner(
            message: '登录仅用于家庭成员身份标识与数据写入鉴权；'
                '健康与照片数据始终端到端加密，云端不可见明文。',
            tone: StatusBannerTone.info,
          ),
        ],
      ),
    );
  }

  static String _maskPhone(String phone) {
    if (phone.length < 7) return phone;
    final digits = phone.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length == 11) {
      return '${digits.substring(0, 3)}****${digits.substring(7)}';
    }
    return phone;
  }
}
