import 'ai_vendors.dart';

/// AI 配置：OpenAI 兼容接口（OpenAI / DeepSeek / GLM / Ollama 等通用）。
/// 配置主体存设置表；apiKey 只存系统钥匙串（见 providers.dart 的 AiConfigNotifier）。
class AiConfig {
  AiConfig({
    this.enabled = false,
    this.provider = '',
    this.baseUrl = 'https://api.openai.com/v1',
    this.apiKey = '',
    this.model = 'gpt-4o-mini',
    this.temperature = 0.3,
  });

  bool enabled;

  /// 厂商 id（见 ai_vendors.dart）；'' = 自定义自建服务。
  /// 只用于设置页回显与「本地服务免 Key」判断，请求本身只看 baseUrl。
  String provider;
  String baseUrl;
  String apiKey;
  String model;
  double temperature;

  /// 本地服务（Ollama 等）不需要真实 Key。
  bool get needsKey => aiVendorById(provider)?.requiresKey ?? true;

  /// 可用判定：启用 + 地址 + 模型 +（Key 或本地服务）。
  /// 注意 model 也要有值——只有地址和 Key 时请求必然 400。
  bool get isReady =>
      enabled &&
      baseUrl.trim().isNotEmpty &&
      model.trim().isNotEmpty &&
      (apiKey.trim().isNotEmpty || !needsKey);

  factory AiConfig.fromJson(Map<String, dynamic> json) {
    final baseUrl = json['baseUrl'] as String? ?? 'https://api.openai.com/v1';
    final rawProvider = json['provider'] as String? ?? '';
    return AiConfig(
      enabled: json['enabled'] as bool? ?? false,
      // 老配置只存了 baseUrl：按地址反查厂商，UI 才不会显示成「自定义」。
      provider:
          rawProvider.isNotEmpty ? rawProvider : (aiVendorByUrl(baseUrl)?.id ?? ''),
      baseUrl: baseUrl,
      apiKey: json['apiKey'] as String? ?? '',
      model: json['model'] as String? ?? 'gpt-4o-mini',
      temperature: (json['temperature'] as num?)?.toDouble() ?? 0.3,
    );
  }

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'provider': provider,
        'baseUrl': baseUrl,
        'apiKey': apiKey,
        'model': model,
        'temperature': temperature,
      };
}
