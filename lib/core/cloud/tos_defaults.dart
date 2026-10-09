/// TOS（自建对象存储）默认配置。
///
/// 安全策略（v2）：客户端**不再内置任何 AK/SK**——
/// 历史版本曾硬编码一组默认写入密钥，属于高危泄漏（任何人反编译
/// App 即可获得该桶的写权限）。现已：
/// 1. 移除内置凭证，endpoint/bucket 留空由用户自填；
/// 2. 推荐改用「家庭与同步 → 腾讯云服务」路径（CloudBase），
///    那条链路只用登录用户身份，无任何静态密钥落在客户端。
class TosDefaults {
  TosDefaults._();

  /// 自建 TOS endpoint（形如 tos-s3-cn-beijing.volces.com），用户自填。
  static const String endpoint = '';

  /// 自建桶名，用户自填。
  static const String bucket = '';

  /// 已废弃：不再内置 AK（恒为空）。
  @Deprecated('客户端不再内置凭证；请在高级设置中由用户自行填写')
  static const String accessKey = '';

  /// 已废弃：不再内置 SK（恒为空）。
  @Deprecated('客户端不再内置凭证；请在高级设置中由用户自行填写')
  static const String secretKey = '';
}
