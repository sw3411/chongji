import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/cloud/cb_client.dart';
import '../../core/cloud/cb_social.dart';
import '../../shared/widgets/common.dart';

/// 云服务账号页：登录状态 / 匿名登录 / 手机验证码登录与匿名转正 / 图形风控校验 / 环境 ID 配置 / 登出。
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

  /// 云环境不可用错误码（`env_isolated` 欠费隔离 / `env_invalid` 环境不存在或已到期销毁）。
  String? _serviceDownCode;

  CbClient get _cb => ref.read(cbClientProvider);

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  Future<void> _loadProfile() async {
    setState(() => _busy = true);
    try {
      await _cb.restoreOnce();
      if (!mounted) return;
      if (!_cb.isLoggedIn) {
        setState(() => _profile = null);
        return;
      }
      final p = await _cb.profile();
      if (mounted) {
        setState(() {
          _profile = p;
          _serviceDownCode = null;
        });
      }
    } on CbException catch (e) {
      // 环境到期隔离或已回收销毁：不是登录态问题，别清会话，置顶展示诊断横幅与环境配置入口。
      if (e.serviceUnavailable) {
        if (mounted) setState(() => _serviceDownCode = e.code);
        return;
      }
      // 会话已被服务端吊销（401）：清本地态，回到未登录。
      if (e.code == 'unauthorized') {
        await _cb.clearSession();
        ref.invalidate(cbAuthStateProvider);
        if (mounted) setState(() => _profile = null);
      }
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
      if (e.serviceUnavailable && mounted) {
        setState(() => _serviceDownCode = e.code);
      }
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
        ref.invalidate(cbAuthStateProvider);
        await _loadProfile();
        if (mounted) showAutoToast(context, '已登录（本机身份）');
      });

  // ---------- 手机验证码与风控图形验证码 ----------

  String? _validated11Phone() {
    final phone = _CnPhoneInputFormatter.extract11(_phoneCtl.text);
    if (!RegExp(r'^1[3-9]\d{9}$').hasMatch(phone)) {
      showAutoToast(context, '请输入有效的 11 位中国大陆手机号');
      return null;
    }
    if (_phoneCtl.text != phone) {
      _phoneCtl.value = TextEditingValue(
        text: phone,
        selection: TextSelection.collapsed(offset: phone.length),
      );
    }
    return phone;
  }

  void _startCountdown() {
    setState(() => _countdown = 60);
    Future.doWhile(() async {
      await Future<void>.delayed(const Duration(seconds: 1));
      if (!mounted) return false;
      setState(() => _countdown--);
      return _countdown > 0;
    });
  }

  Future<void> _sendCode() async {
    if (_busy || _countdown > 0) return;
    final phone = _validated11Phone();
    if (phone == null) return;

    setState(() => _busy = true);
    var needCaptcha = false;
    try {
      _verificationId = await _cb.sendSmsCode(phone);
      _phoneOfCode = phone;
      _serviceDownCode = null;
      if (!mounted) return;
      _startCountdown();
      showAutoToast(context, '验证码已发送，10 分钟内有效');
    } on CbException catch (e) {
      if (e.captchaRequired) {
        needCaptcha = true;
      } else {
        if (e.serviceUnavailable && mounted) {
          setState(() => _serviceDownCode = e.code);
        }
        if (mounted) showAutoToast(context, e.message);
      }
    } catch (e) {
      if (mounted) showAutoToast(context, '发送失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }

    if (needCaptcha && mounted) {
      final captchaToken = await showDialog<String>(
        context: context,
        builder: (_) => _ImageCaptchaDialog(cb: _cb),
      );
      if (captchaToken != null && captchaToken.isNotEmpty && mounted) {
        await _run(() async {
          _verificationId = await _cb.sendSmsCode(
            phone,
            captchaToken: captchaToken,
          );
          _phoneOfCode = phone;
          _serviceDownCode = null;
          if (!mounted) return;
          _startCountdown();
          showAutoToast(context, '验证码已发送，10 分钟内有效');
        });
      }
    }
  }

  Future<void> _signInPhone() => _run(() async {
        final phone = _validated11Phone();
        if (phone == null) return;
        final code = _codeCtl.text.trim();
        if (code.length < 4) {
          showAutoToast(context, '请输入收到的短信验证码');
          return;
        }
        if (_verificationId == null) {
          showAutoToast(context, '请先点击「获取验证码」');
          return;
        }
        if (_phoneOfCode != null && phone != _phoneOfCode) {
          showAutoToast(context, '手机号已修改，请重新获取验证码');
          return;
        }
        final wasAnon = _cb.isLoggedIn &&
            ((_profile?['phone_number'] as String?)?.isEmpty ?? true);
        try {
          await _cb.signInWithPhoneCode(
            _verificationId!,
            code,
            phone,
            upgradeAnonymous: wasAnon,
          );
        } on CbException catch (e) {
          // 仅在验证码真过期/失效时清掉旧 vid；输错数字保留 vid 供用户立即修正重试。
          if (e.code == 'verification_stale') {
            _verificationId = null;
            _phoneOfCode = null;
          }
          rethrow;
        }
        _codeCtl.clear();
        _verificationId = null;
        _phoneOfCode = null;
        _serviceDownCode = null;
        ref.invalidate(cbAuthStateProvider);
        // 同步本人手机号到社交 users 镜像表，确保好友立即可通过手机号搜到。
        try {
          await CbSocial(_cb).upsertMyProfile();
        } catch (_) {}
        await _loadProfile();
        if (mounted) {
          showAutoToast(context, wasAnon ? '手机号绑定成功 🎉' : '登录成功 🎉');
        }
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
      ref.invalidate(cbAuthStateProvider);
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

  Future<void> _openEnvConfigDialog() async {
    await CloudBaseConfig.loadSaved();
    if (!mounted) return;
    final changed = await showDialog<bool>(
      context: context,
      builder: (_) => _CloudEnvConfigDialog(cb: _cb),
    );
    if (changed == true && mounted) {
      ref.invalidate(cbAuthStateProvider);
      setState(() {
        _profile = null;
        _verificationId = null;
        _phoneOfCode = null;
        _serviceDownCode = null;
      });
      showAutoToast(context, '云环境已更新：${CloudBaseConfig.envId}');
      await _loadProfile();
    }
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
          autofillHints: const [AutofillHints.telephoneNumber],
          inputFormatters: [_CnPhoneInputFormatter()],
          decoration: const InputDecoration(
            labelText: '手机号',
            hintText: '11 位中国大陆手机号（支持直接粘贴）',
            prefixText: '+86 ',
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _codeCtl,
                keyboardType: TextInputType.number,
                autofillHints: const [AutofillHints.oneTimeCode],
                maxLength: 8,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(
                  labelText: '短信验证码',
                  hintText: '6 位数字',
                  counterText: '',
                ),
                onSubmitted: (_) => _signInPhone(),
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
    final isEnvInvalid = _serviceDownCode == CbClient.envInvalidCode;

    return PageScaffold(
      title: '云服务账号',
      showBack: true,
      actions: [
        IconButton(
          tooltip: '云环境配置',
          icon: const Icon(PhosphorIconsDuotone.gearSix),
          onPressed: _busy ? null : _openEnvConfigDialog,
        ),
      ],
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
                              ? '正在连接云服务…'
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
                        const SizedBox(height: 4),
                        GestureDetector(
                          onTap: _busy ? null : _openEnvConfigDialog,
                          child: Text(
                            '当前环境：${CloudBaseConfig.envId}${CloudBaseConfig.hasCustomEnvId ? '（自定义）' : ''} · 点击配置',
                            style: AppTheme.captionSm(p.textTertiary),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          // 服务端环境级故障（404 环境已销毁 / 402 欠费隔离）：明确原因 + 一键配置新环境。
          if (_serviceDownCode != null) ...[
            StatusBanner(
              tone: StatusBannerTone.danger,
              message: isEnvInvalid
                  ? '当前云开发环境（${CloudBaseConfig.envId}）已过期回收或不存在（服务端 INVALID_ENV），'
                      '短信验证码与登录均无法连接，本机宠物数据不受影响。'
                      '请在腾讯云开发控制台新建环境（开启匿名登录与手机短信登录），并点击下方按钮填入新环境 ID。'
                  : '云服务暂时不可用：环境已到期或欠费被隔离（服务端 402）。'
                      '登录与家庭同步都会失败，本机数据不受影响。'
                      '请到腾讯云开发控制台续费，或更换新的环境 ID。',
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: _busy ? null : _openEnvConfigDialog,
                    icon: const Icon(PhosphorIconsDuotone.slidersHorizontal, size: 18),
                    label: const Text('更换环境 ID'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _busy
                        ? null
                        : () => _cb.isLoggedIn ? _loadProfile() : _signInAnon(),
                    icon: const Icon(PhosphorIconsDuotone.arrowsClockwise, size: 18),
                    label: const Text('重试连接'),
                  ),
                ),
              ],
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
            Text('手机号登录 / 注册', style: AppTheme.label(p.textTertiary)),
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
              _buildPhoneVerificationForm(submitLabel: '验证并绑定'),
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
    final digits = _CnPhoneInputFormatter.extract11(phone);
    if (digits.length == 11) {
      return '${digits.substring(0, 3)}****${digits.substring(7)}';
    }
    return phone;
  }
}

/// 智能手机号输入格式化器：支持通讯录/自动填充带 `+86`、空格或短横线粘贴，自动提取 11 位号码。
class _CnPhoneInputFormatter extends TextInputFormatter {
  static String extract11(String raw) {
    var s = raw.trim().replaceAll(RegExp(r'[\s\-()]'), '');
    if (s.startsWith('+86')) {
      s = s.substring(3);
    } else if (s.startsWith('0086')) {
      s = s.substring(4);
    } else if (s.length == 13 && s.startsWith('861')) {
      s = s.substring(2);
    }
    final digits = s.replaceAll(RegExp(r'[^0-9]'), '');
    return digits.length > 11 ? digits.substring(0, 11) : digits;
  }

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final cleaned = extract11(newValue.text);
    return TextEditingValue(
      text: cleaned,
      selection: TextSelection.collapsed(offset: cleaned.length),
    );
  }
}

/// CloudBase 环境 ID 配置弹窗：允许在原内置环境过期后直接切换新环境，无需重编 APK。
class _CloudEnvConfigDialog extends StatefulWidget {
  const _CloudEnvConfigDialog({required this.cb});

  final CbClient cb;

  @override
  State<_CloudEnvConfigDialog> createState() => _CloudEnvConfigDialogState();
}

class _CloudEnvConfigDialogState extends State<_CloudEnvConfigDialog> {
  late final TextEditingController _ctl;
  String? _err;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _ctl = TextEditingController(
      text: CloudBaseConfig.hasCustomEnvId ? CloudBaseConfig.envId : '',
    );
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  Future<void> _save(String? raw) async {
    setState(() {
      _saving = true;
      _err = null;
    });
    try {
      await widget.cb.switchEnvId(raw);
      if (mounted) Navigator.of(context).pop(true);
    } on CbException catch (e) {
      if (mounted) setState(() => _err = e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return AlertDialog(
      title: const Text('配置腾讯云 CloudBase 环境'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '当前生效：${CloudBaseConfig.envId}',
              style: AppTheme.footnote(p.textSecondary),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _ctl,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: '新环境 ID 或网关地址',
                hintText: '如 chongji-xxxx',
                errorText: _err,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              '新建环境要求：\n'
              '1. 推荐选择上海地域（ap-shanghai，支持短信验证码）；\n'
              '2. 控制台 → 身份认证 → 登录方式中开启「匿名登录」与「手机短信验证码」。',
              style: AppTheme.captionSm(p.textSecondary),
            ),
          ],
        ),
      ),
      actions: [
        if (CloudBaseConfig.hasCustomEnvId)
          TextButton(
            onPressed: _saving ? null : () => _save(null),
            child: const Text('恢复默认'),
          ),
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _saving
              ? null
              : () {
                  final v = _ctl.text.trim();
                  if (v.isEmpty) {
                    setState(() => _err = '请输入环境 ID');
                    return;
                  }
                  _save(v);
                },
          child: const Text('保存切换'),
        ),
      ],
    );
  }
}

/// 短信风控图形验证码弹窗：展示服务端下发的验证码图片，由用户本人输入以换取 `x-captcha-token`。
class _ImageCaptchaDialog extends StatefulWidget {
  const _ImageCaptchaDialog({required this.cb});

  final CbClient cb;

  @override
  State<_ImageCaptchaDialog> createState() => _ImageCaptchaDialogState();
}

class _ImageCaptchaDialogState extends State<_ImageCaptchaDialog> {
  final _keyCtl = TextEditingController();
  Uint8List? _imageBytes;
  String? _token;
  String? _error;
  bool _loading = true;
  bool _verifying = false;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  @override
  void dispose() {
    _keyCtl.dispose();
    super.dispose();
  }

  Future<void> _fetch() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await widget.cb.fetchImageCaptcha();
      final comma = res.imageDataUri.indexOf(',');
      final b64 =
          comma >= 0 ? res.imageDataUri.substring(comma + 1) : res.imageDataUri;
      final bytes = base64Decode(b64.trim());
      if (mounted) {
        setState(() {
          _imageBytes = bytes;
          _token = res.token;
          _keyCtl.clear();
        });
      }
    } on CbException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = '加载验证码失败：$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _submit() async {
    final token = _token;
    final key = _keyCtl.text.trim();
    if (token == null || key.isEmpty) {
      setState(() => _error = '请输入图片中的字符');
      return;
    }
    setState(() {
      _verifying = true;
      _error = null;
    });
    try {
      final captchaToken = await widget.cb.verifyImageCaptcha(
        token: token,
        key: key,
      );
      if (mounted) Navigator.of(context).pop(captchaToken);
    } on CbException catch (e) {
      if (mounted) {
        setState(() => _error = e.message);
        if (e.code == 'captcha_expired' || e.code == 'captcha_used') {
          unawaited(_fetch());
        }
      }
    } finally {
      if (mounted) setState(() => _verifying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return AlertDialog(
      title: const Text('安全验证'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '发送短信前请先输入下图中的字符：',
            style: AppTheme.footnote(p.textSecondary),
          ),
          const SizedBox(height: 12),
          GestureDetector(
            onTap: _loading ? null : _fetch,
            child: Container(
              height: 64,
              decoration: BoxDecoration(
                color: p.surfaceAlt,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: p.divider),
              ),
              alignment: Alignment.center,
              child: _loading
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : _imageBytes != null
                      ? Image.memory(_imageBytes!, fit: BoxFit.contain)
                      : Text(
                          '点击重试加载图片',
                          style: AppTheme.footnote(p.textSecondary),
                        ),
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: _loading ? null : _fetch,
              child: const Text('看不清？换一张'),
            ),
          ),
          TextField(
            controller: _keyCtl,
            autofocus: true,
            textCapitalization: TextCapitalization.characters,
            decoration: InputDecoration(
              labelText: '图形验证码',
              errorText: _error,
            ),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _verifying ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: (_loading || _verifying) ? null : _submit,
          child: const Text('确认发送短信'),
        ),
      ],
    );
  }
}
