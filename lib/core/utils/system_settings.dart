import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 系统设置跳转（MethodChannel: chongji/system）。
class SystemSettings {
  static const _channel = MethodChannel('chongji/system');

  /// 打开本 App 的系统通知设置页（失败返回 false）。
  static Future<bool> openNotificationSettings() async {
    try {
      return await _channel.invokeMethod<bool>('openNotificationSettings') ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}

/// 通知权限被拒后的统一引导：说明 + 「去设置」跳系统页。
Future<void> showNotificationPermissionDialog(BuildContext context) async {
  final cs = Theme.of(context).colorScheme;
  await showDialog<void>(
    context: context,
    builder: (dialogCtx) => AlertDialog(
      title: const Text('通知权限未开启'),
      content: const Text(
          '到期提醒、用药打卡与每日摘要都依赖系统通知。\n请在系统设置中允许宠迹的通知权限。'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogCtx),
          child: const Text('取消'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: cs.primary),
          onPressed: () {
            Navigator.pop(dialogCtx);
            SystemSettings.openNotificationSettings();
          },
          child: const Text('去设置'),
        ),
      ],
    ),
  );
}
