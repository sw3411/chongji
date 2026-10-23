/// 应用级常量：改名只动这里。
class AppInfo {
  AppInfo._();

  static const String appName = '宠迹';
  static const String appTagline = '看见它的每一天';
  static const String appVersion = '1.0.0';
  static const String backupFormat = 'chongji-backup';

  /// 备份格式版本。v2 起补入用药计划/打卡、AI 会话，并且导出会剔除
  /// 设备本地敏感键（家庭密码、设备身份）；v1 文件仍可恢复（缺的集合跳过）。
  static const int backupVersion = 2;
}
