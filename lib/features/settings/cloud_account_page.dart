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

/// 云服务账号页：登录状态 / 匿名登录 / 邮箱验证码 · 用户名密码 · 手机验证码登录与匿名转正 / 图形风控校验 / 环境 ID 配置 / 登出。
class CloudAccountPage extends ConsumerStatefulWidget {
  const CloudAccountPage({super.key});

  @override
  ConsumerState<CloudAccountPage> createState() => _CloudAccountPageState();
}

/// 登录方式：邮箱验证码（默认，推荐）/ 用户名密码 / 手机短信（需自配短信服务商）。
enum _LoginMode { email, password, phone }

class _CloudAccountPageState extends ConsumerState<CloudAccountPage> {
  /// 页面加载 / 登录提交 / 登出中。
  bool _busy = false;

  /// 发验证码中——与 [_busy] 解耦：进页面加载账号信息期间也能先发码，按钮不会「点了没反应」。
  bool _sending = false;
  Map<String, dynamic>? _profile;

  _LoginMode _mode = _LoginMode.email;

  /// 用户名密码模式是否处于「注册」：未手动切换时，匿名转正默认注册、未登录默认登录。
  bool? _pwdRegisterChoice;
  bool _obscure = true;

  String? _verificationId; // 发码返回的验证会话 id，提交时回传
  String? _identityOfCode; // 发码时的身份（'email:x' / 'phone:x'），提交时校验未变更
  bool _everSent = false;
  int _countdown = 0;
  Timer? _countdownTimer;

  final _emailCtl = TextEditingController();
  final _phoneCtl = TextEditingController();
  final _codeCtl = TextEditingController();
  final _userCtl = TextEditingController();
  final _pwdCtl = TextEditingController();
  final _pwd2Ctl = TextEditingController();
  final _codeFocus = FocusNode();
  final _pwdFocus = FocusNode();
  final _pwd2Focus = FocusNode();

  /// 云环境不可用错误码（`env_isolated` 欠费隔离 / `env_invalid` 环境不存在或已到期销毁）。
  String? _serviceDownCode;

  static const _emailDomains = [
    'qq.com',
    '163.com',
    '126.com',
    'foxmail.com',
    'gmail.com',
    'outlook.com',
    'icloud.com',
  ];

  CbClient get _cb => ref.read(cbClientProvider);

  /// 登出后再登别的账号也算换身份，所以记住本页见过的上一个。
  String? _signedOutSub;
  String? get _lastSub => _cb.sub ?? _signedOutSub;

  bool get _pwdRegister => _pwdRegisterChoice ?? _isAnon;

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    for (final c in [
      _emailCtl,
      _phoneCtl,
      _codeCtl,
      _userCtl,
      _pwdCtl,
      _pwd2Ctl,
    ]) {
      c.dispose();
    }
    for (final f in [_codeFocus, _pwdFocus, _pwd2Focus]) {
      f.dispose();
    }
    super.dispose();
  }

  // ---------- 账号信息 ----------

  String? _str(String key) {
    final v = _profile?[key];
    return v is String && v.trim().isNotEmpty ? v.trim() : null;
  }

  /// 当前正式身份展示（用户名 > 邮箱 > 手机号）；匿名返回 null。
  String? get _identityLabel {
    final u = _str('username');
    final e = _str('email');
    final ph = _str('phone_number');
    if (u != null) return '用户名 $u';
    if (e != null) return '邮箱 ${_maskEmail(e)}';
    if (ph != null) return '手机 ${_maskPhone(ph)}';
    return null;
  }

  bool get _isAnon =>
      _cb.isLoggedIn &&
      !_cb.isFormalSession &&
      (_profile?['is_anonymous'] == true || _identityLabel == null);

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

  void _toast(String msg) {
    if (mounted) showAutoToast(context, msg);
  }

  static void _setText(TextEditingController c, String text) {
    c.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  /// 登录成功后的统一收尾：刷新登录态 → 同步社交镜像 → 重新拉账号信息。
  Future<void> _afterSignedIn({
    required bool bound,
    required String what,
    required String? previousSub,
  }) async {
    _serviceDownCode = null;
    ref.invalidate(cbAuthStateProvider);
    try {
      await CbSocial(_cb).upsertMyProfile();
    } catch (_) {}
    await _loadProfile();
    // 该账号早已注册，或服务端没接受匿名转正时，云端身份会变，不能说「绑定成功」。
    final kept = previousSub == null || previousSub == _cb.sub;
    _toast(!bound
        ? '登录成功 🎉'
        : kept
            ? '$what绑定成功 🎉'
            : '已登录该$what账号，本机记录和家庭都还在');
    // 账号变了要尽快把家庭成员登记换过来。
    if (!kept) unawaited(syncAllSpaces(ref.read));
  }

  // ---------- 匿名登录 ----------

  Future<void> _signInAnon() => _run(() async {
    await _cb.ensureSession();
    ref.invalidate(cbAuthStateProvider);
    await _loadProfile();
    _toast('已登录（本机身份）');
  });

  // ---------- 验证码（邮箱 / 手机） ----------

  void _resetCode() {
    _countdownTimer?.cancel();
    _countdown = 0;
    _everSent = false;
    _verificationId = null;
    _identityOfCode = null;
    _codeCtl.clear();
  }

  void _startCountdown() {
    _countdownTimer?.cancel();
    setState(() {
      _countdown = 60;
      _everSent = true;
    });
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      setState(() => _countdown--);
      if (_countdown <= 0) t.cancel();
    });
  }

  /// 校验并归一当前验证码模式的身份输入；非法时提示并返回 null。
  ({String key, String value})? _codeIdentity() {
    try {
      if (_mode == _LoginMode.email) {
        final e = CbClient.normalizeEmail(_emailCtl.text);
        if (_emailCtl.text != e) _setText(_emailCtl, e);
        return (key: 'email', value: e);
      }
      final ph = _CnPhoneInputFormatter.extract11(_phoneCtl.text);
      CbClient.normalizeCnPhone(ph);
      if (_phoneCtl.text != ph) _setText(_phoneCtl, ph);
      return (key: 'phone', value: ph);
    } on CbException catch (e) {
      _toast(e.message);
      return null;
    }
  }

  Future<void> _sendCode() async {
    if (_sending || _countdown > 0) return;
    final id = _codeIdentity();
    if (id == null) return;
    String? captchaToken;
    // 最多两轮：首发触发风控 captcha_required → 弹图形验证码 → 带 token 重发一次。
    for (var attempt = 0; attempt < 2; attempt++) {
      setState(() => _sending = true);
      var needCaptcha = false;
      try {
        _verificationId = id.key == 'email'
            ? await _cb.sendEmailCode(id.value, captchaToken: captchaToken)
            : await _cb.sendSmsCode(id.value, captchaToken: captchaToken);
        _identityOfCode = '${id.key}:${id.value}';
        _serviceDownCode = null;
        if (!mounted) return;
        _startCountdown();
        _codeFocus.requestFocus();
        _toast(
          id.key == 'email'
              ? '验证码已发送至 ${_maskEmail(id.value)}，10 分钟内有效；没收到请查看垃圾邮件'
              : '验证码已发送至 ${_maskPhone(id.value)}，10 分钟内有效',
        );
        return;
      } on CbException catch (e) {
        if (e.captchaRequired && attempt == 0) {
          needCaptcha = true;
        } else {
          if (e.serviceUnavailable && mounted) {
            setState(() => _serviceDownCode = e.code);
          }
          _toast(e.message);
          return;
        }
      } catch (e) {
        _toast('发送失败：$e');
        return;
      } finally {
        if (mounted) setState(() => _sending = false);
      }
      if (!needCaptcha || !mounted) return;
      captchaToken = await showDialog<String>(
        context: context,
        builder: (_) => _ImageCaptchaDialog(cb: _cb),
      );
      if (captchaToken == null || captchaToken.isEmpty || !mounted) return;
    }
  }

  Future<void> _pasteCode() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final m = RegExp(r'(?<!\d)\d{4,8}(?!\d)').firstMatch(data?.text ?? '');
    if (m == null) {
      _toast('剪贴板里没有找到验证码');
      return;
    }
    _setText(_codeCtl, m.group(0)!);
  }

  Future<void> _submitCode() => _run(() async {
    final id = _codeIdentity();
    if (id == null) return;
    final code = _codeCtl.text.trim();
    if (code.length < 4) {
      _toast('请输入收到的验证码');
      _codeFocus.requestFocus();
      return;
    }
    if (_verificationId == null) {
      _toast('请先点击「获取验证码」');
      return;
    }
    if (_identityOfCode != '${id.key}:${id.value}') {
      _toast(id.key == 'email' ? '邮箱已修改，请重新获取验证码' : '手机号已修改，请重新获取验证码');
      return;
    }
    final wasAnon = _isAnon;
    final previousSub = _lastSub;
    try {
      if (id.key == 'email') {
        await _cb.signInWithEmailCode(
          _verificationId!,
          code,
          id.value,
          upgradeAnonymous: wasAnon,
        );
      } else {
        await _cb.signInWithPhoneCode(
          _verificationId!,
          code,
          id.value,
          upgradeAnonymous: wasAnon,
        );
      }
    } on CbException catch (e) {
      // 仅在验证码真过期/失效时清掉旧 vid；输错数字保留 vid 供用户立即修正重试。
      if (e.code == 'verification_stale') {
        _verificationId = null;
        _identityOfCode = null;
      }
      rethrow;
    }
    if (mounted) setState(_resetCode);
    await _afterSignedIn(
      bound: wasAnon,
      what: id.key == 'email' ? '邮箱' : '手机号',
      previousSub: previousSub,
    );
  });

  // ---------- 用户名密码 ----------

  Future<void> _submitPassword() => _run(() async {
    final String u;
    try {
      u = CbClient.normalizeUsername(_userCtl.text);
    } on CbException catch (e) {
      _toast(e.message);
      return;
    }
    if (_userCtl.text != u) _setText(_userCtl, u);
    final pwd = _pwdCtl.text;
    if (pwd.isEmpty) {
      _toast('请输入密码');
      _pwdFocus.requestFocus();
      return;
    }
    final register = _pwdRegister;
    final wasAnon = _isAnon;
    final previousSub = _lastSub;
    if (register) {
      final err = CbClient.checkNewPassword(pwd);
      if (err != null) {
        _toast(err);
        _pwdFocus.requestFocus();
        return;
      }
      if (_pwd2Ctl.text != pwd) {
        _toast('两次输入的密码不一致');
        _pwd2Focus.requestFocus();
        return;
      }
      await _cb.signUpWithPassword(u, pwd, upgradeAnonymous: wasAnon);
    } else {
      await _cb.signInWithPassword(u, pwd);
    }
    // 通知 Android 自动填充框架本次凭据已提交 → 弹出「保存密码到 Google 密码管理器」。
    TextInput.finishAutofillContext();
    _pwdCtl.clear();
    _pwd2Ctl.clear();
    _pwdRegisterChoice = null;
    await _afterSignedIn(
      bound: wasAnon && register,
      what: '用户名',
      previousSub: previousSub,
    );
  });

  // ---------- 登出 / 环境 ----------

  Future<void> _signOut() async {
    final ok = await showConfirmDialog(
      context,
      title: '确定退出云服务账号？',
      content: '本机宠物数据保留，之后可重新登录继续同步。',
      confirmLabel: '退出登录',
      destructive: true,
    );
    if (ok != true || !mounted) return;
    await _run(() async {
      _signedOutSub = _cb.sub;
      await _cb.signOut();
      ref.invalidate(cbAuthStateProvider);
      if (mounted) {
        setState(() {
          _profile = null;
          _pwdRegisterChoice = null;
          _resetCode();
        });
        _toast('已登出');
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
        _serviceDownCode = null;
        _resetCode();
      });
      _toast('云环境已更新：${CloudBaseConfig.envId}');
      await _loadProfile();
    }
  }

  // ---------- 表单组件 ----------

  Widget _spinner(Color color) => SizedBox(
    width: 18,
    height: 18,
    child: CircularProgressIndicator(strokeWidth: 2, color: color),
  );

  Widget _primaryButton({
    required String label,
    required IconData icon,
    required VoidCallback onPressed,
  }) {
    final p = context.palette;
    return SizedBox(
      height: 50,
      child: FilledButton.icon(
        onPressed: _busy ? null : onPressed,
        icon: _busy ? _spinner(p.textSecondary) : Icon(icon, size: 20),
        label: Text(_busy ? '请稍候…' : label),
      ),
    );
  }

  Widget _hint(String text) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(text, style: AppTheme.captionSm(p.textTertiary)),
    );
  }

  Widget _buildAccountForm({required bool bind}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SegmentedButton<_LoginMode>(
          segments: const [
            ButtonSegment(value: _LoginMode.email, label: Text('邮箱')),
            ButtonSegment(value: _LoginMode.password, label: Text('账号密码')),
            ButtonSegment(value: _LoginMode.phone, label: Text('手机号')),
          ],
          selected: {_mode},
          showSelectedIcon: false,
          onSelectionChanged: (s) {
            if (s.first == _mode) return;
            HapticFeedback.selectionClick();
            FocusScope.of(context).unfocus();
            setState(() {
              _mode = s.first;
              _resetCode();
            });
          },
        ),
        const SizedBox(height: 14),
        switch (_mode) {
          _LoginMode.email => _buildCodeForm(email: true, bind: bind),
          _LoginMode.password => _buildPasswordForm(bind: bind),
          _LoginMode.phone => _buildCodeForm(email: false, bind: bind),
        },
      ],
    );
  }

  Widget _emailSuggestions() {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: _emailCtl,
      builder: (context, v, _) {
        final t = v.text.trim();
        final at = t.indexOf('@');
        final local = at < 0 ? t : t.substring(0, at);
        if (local.isEmpty) return const SizedBox.shrink();
        final typed = at < 0 ? '' : t.substring(at + 1).toLowerCase();
        final hits = _emailDomains
            .where((d) => d.startsWith(typed) && d != typed)
            .toList();
        if (hits.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: 8),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final d in hits)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ActionChip(
                      label: Text('@$d'),
                      visualDensity: VisualDensity.compact,
                      onPressed: () => _setText(_emailCtl, '$local@$d'),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildCodeForm({required bool email, required bool bind}) {
    final p = context.palette;
    final sendLabel = _countdown > 0
        ? '${_countdown}s'
        : (_everSent ? '重新获取' : '获取验证码');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!email) ...[
          const StatusBanner(
            tone: StatusBannerTone.warning,
            message:
                '云开发自带短信通道已于 2026 年 11 月下线：需在控制台配置自定义短信服务商后才能收到短信，'
                '推荐改用邮箱或账号密码登录。',
          ),
          const SizedBox(height: 10),
        ],
        if (email)
          TextField(
            controller: _emailCtl,
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.send,
            autocorrect: false,
            enableSuggestions: false,
            autofillHints: const [AutofillHints.email],
            inputFormatters: [FilteringTextInputFormatter.deny(RegExp(r'\s'))],
            decoration: const InputDecoration(
              labelText: '邮箱',
              hintText: '如 name@qq.com',
              prefixIcon: Icon(PhosphorIconsDuotone.envelopeSimple, size: 20),
            ),
            onSubmitted: (_) => _sendCode(),
          )
        else
          TextField(
            controller: _phoneCtl,
            keyboardType: TextInputType.phone,
            textInputAction: TextInputAction.send,
            autofillHints: const [AutofillHints.telephoneNumber],
            inputFormatters: [_CnPhoneInputFormatter()],
            decoration: const InputDecoration(
              labelText: '手机号',
              hintText: '11 位中国大陆手机号（支持直接粘贴）',
              prefixText: '+86 ',
            ),
            onSubmitted: (_) => _sendCode(),
          ),
        if (email) _emailSuggestions(),
        const SizedBox(height: 10),
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: TextField(
                controller: _codeCtl,
                focusNode: _codeFocus,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.done,
                autofillHints: const [AutofillHints.oneTimeCode],
                maxLength: 8,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: InputDecoration(
                  labelText: email ? '邮箱验证码' : '短信验证码',
                  hintText: '6 位数字',
                  counterText: '',
                  suffixIcon: IconButton(
                    tooltip: '粘贴验证码',
                    icon: const Icon(
                      PhosphorIconsDuotone.clipboardText,
                      size: 20,
                    ),
                    onPressed: _pasteCode,
                  ),
                ),
                onSubmitted: (_) => _submitCode(),
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              height: 50,
              child: OutlinedButton(
                onPressed: (_sending || _countdown > 0) ? null : _sendCode,
                child: _sending
                    ? _spinner(p.accent)
                    : Text(
                        sendLabel,
                        style: const TextStyle(
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        _primaryButton(
          label: bind ? '验证并绑定' : '登录 / 注册',
          icon: email
              ? PhosphorIconsDuotone.envelopeSimple
              : PhosphorIconsDuotone.phone,
          onPressed: _submitCode,
        ),
        _hint(
          email
              ? '新邮箱会自动注册。收不到验证码请查看「垃圾邮件 / 广告邮件」，复制后点输入框右侧图标一键粘贴。'
              : '新手机号会自动注册。',
        ),
      ],
    );
  }

  Widget _buildPasswordForm({required bool bind}) {
    final register = _pwdRegister;
    final eye = IconButton(
      tooltip: _obscure ? '显示密码' : '隐藏密码',
      icon: Icon(
        _obscure ? PhosphorIconsDuotone.eye : PhosphorIconsDuotone.eyeSlash,
        size: 20,
      ),
      onPressed: () => setState(() => _obscure = !_obscure),
    );
    // AutofillGroup：让 Android 自动填充框架把用户名+密码识别为同一组凭据（一键填充 / 提交后保存）。
    return AutofillGroup(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _userCtl,
            textInputAction: TextInputAction.next,
            autocorrect: false,
            enableSuggestions: false,
            maxLength: 25,
            autofillHints: [
              register ? AutofillHints.newUsername : AutofillHints.username,
            ],
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9_\-]')),
              _LowerCaseFormatter(),
            ],
            decoration: InputDecoration(
              labelText: '用户名',
              hintText: '小写字母开头，6–25 位',
              counterText: '',
              prefixIcon: const Icon(PhosphorIconsDuotone.userCircle, size: 20),
              helperText: register ? CbClient.usernameRuleText : null,
              helperMaxLines: 2,
            ),
            onSubmitted: (_) => _pwdFocus.requestFocus(),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _pwdCtl,
            focusNode: _pwdFocus,
            obscureText: _obscure,
            autocorrect: false,
            enableSuggestions: false,
            keyboardType: TextInputType.visiblePassword,
            textInputAction: register
                ? TextInputAction.next
                : TextInputAction.done,
            maxLength: 60,
            autofillHints: [
              register ? AutofillHints.newPassword : AutofillHints.password,
            ],
            decoration: InputDecoration(
              labelText: '密码',
              hintText: register ? '至少 8 位，含字母和数字' : null,
              counterText: '',
              prefixIcon: const Icon(PhosphorIconsDuotone.lockKey, size: 20),
              suffixIcon: eye,
            ),
            onSubmitted: (_) =>
                register ? _pwd2Focus.requestFocus() : _submitPassword(),
          ),
          if (register) ...[
            const SizedBox(height: 10),
            TextField(
              controller: _pwd2Ctl,
              focusNode: _pwd2Focus,
              obscureText: _obscure,
              autocorrect: false,
              enableSuggestions: false,
              keyboardType: TextInputType.visiblePassword,
              textInputAction: TextInputAction.done,
              maxLength: 60,
              autofillHints: const [AutofillHints.newPassword],
              decoration: const InputDecoration(
                labelText: '确认密码',
                counterText: '',
                prefixIcon: Icon(PhosphorIconsDuotone.password, size: 20),
              ),
              onSubmitted: (_) => _submitPassword(),
            ),
          ],
          const SizedBox(height: 14),
          _primaryButton(
            label: register ? (bind ? '注册并绑定' : '注册并登录') : '登录',
            icon: register
                ? PhosphorIconsDuotone.userPlus
                : PhosphorIconsDuotone.signIn,
            onPressed: _submitPassword,
          ),
          Align(
            child: TextButton(
              onPressed: _busy
                  ? null
                  : () => setState(() {
                      _pwdRegisterChoice = !register;
                      _pwd2Ctl.clear();
                    }),
              child: Text(register ? '已有账号？去登录' : '还没有账号？注册新账号'),
            ),
          ),
          _hint(
            bind
                ? (register
                      ? '注册后当前匿名身份直接升级为该账号，家庭成员关系保持不变。'
                      : '登录已有账号会切换到该账号身份（当前匿名身份不会合并）。')
                : '暂不支持找回密码，请妥善保存；可让系统密码管理器记住。',
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final logged = _cb.isLoggedIn;
    final identity = _identityLabel;
    final isAnon = _isAnon;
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
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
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
                              ? (!isAnon && identity != null
                                    ? '已登录 · $identity'
                                    : '已登录（本机匿名身份）')
                              : '未登录',
                          style: AppTheme.cardTitle(p.textPrimary),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          logged
                              ? (!isAnon ? '正式账号，可跨设备找回' : '绑定邮箱或用户名后可跨设备使用')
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
                        '验证码与登录均无法连接，本机宠物数据不受影响。'
                        '请在腾讯云开发控制台新建环境（开启匿名、邮箱验证码与用户名密码登录），并点击下方按钮填入新环境 ID。'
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
                    icon: const Icon(
                      PhosphorIconsDuotone.slidersHorizontal,
                      size: 18,
                    ),
                    label: const Text('更换环境 ID'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _busy
                        ? null
                        : () => _cb.isLoggedIn ? _loadProfile() : _signInAnon(),
                    icon: const Icon(
                      PhosphorIconsDuotone.arrowsClockwise,
                      size: 18,
                    ),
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
              label: const Text('本机匿名登录（无需账号）'),
            ),
            const SizedBox(height: 20),
            Text('账号登录 / 注册', style: AppTheme.label(p.textTertiary)),
            const SizedBox(height: 8),
            _buildAccountForm(bind: false),
          ],

          if (logged) ...[
            if (isAnon) ...[
              Text('升级为正式账号（可跨设备找回身份）', style: AppTheme.label(p.textTertiary)),
              const SizedBox(height: 8),
              _buildAccountForm(bind: true),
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
            message:
                '登录仅用于家庭成员身份标识与数据写入鉴权；'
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

  static String _maskEmail(String email) {
    final at = email.indexOf('@');
    if (at <= 0) return email;
    final local = email.substring(0, at);
    final shown = local.length <= 2
        ? local.substring(0, 1)
        : local.substring(0, 2);
    return '$shown***${email.substring(at)}';
  }
}

/// 用户名输入统一转小写（服务端规则只接受小写）。
class _LowerCaseFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) => newValue.copyWith(text: newValue.text.toLowerCase());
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
              '1. 推荐选择上海地域（ap-shanghai）；\n'
              '2. 控制台 → 身份认证 → 登录方式中开启「匿名登录」「邮箱验证码」「用户名密码」；\n'
              '3. 短信验证码需另配自定义短信服务商（云开发自带短信包已下线）。',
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

/// 发码风控图形验证码弹窗：展示服务端下发的验证码图片，由用户本人输入以换取 `x-captcha-token`。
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
      final b64 = comma >= 0
          ? res.imageDataUri.substring(comma + 1)
          : res.imageDataUri;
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
          Text('发送验证码前请先输入下图中的字符：', style: AppTheme.footnote(p.textSecondary)),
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
                  : Text('点击重试加载图片', style: AppTheme.footnote(p.textSecondary)),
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
            decoration: InputDecoration(labelText: '图形验证码', errorText: _error),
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
          child: const Text('确认发送'),
        ),
      ],
    );
  }
}
