/// AI 服务商目录（OpenAI 兼容接口）。
///
/// 设计目标：**用户只需要填 API Key**。
/// - 选中厂商 → 接口地址与默认模型自动填好；
/// - 配置页会尝试 `GET {baseUrl}/models` 实时拉取该 Key 可用的模型列表
///   （实测 2026-10：DeepSeek / 智谱 GLM / 通义 DashScope / Moonshot /
///   SiliconFlow / OpenAI / 火山方舟 都支持，返回 401 表示端点存在但需鉴权）；
/// - 拉取失败（离线 / 服务商不支持 / 自定义自建服务）时回退到本文件的
///   [AiVendor.fallbackModels] 预置清单，不影响手填。
class AiVendor {
  const AiVendor({
    required this.id,
    required this.name,
    required this.baseUrl,
    required this.defaultModel,
    this.fallbackModels = const [],
    this.keyPrefix = 'sk-',
    this.keyHint = '',
    this.consoleUrl = '',
    this.requiresKey = true,
  });

  /// 稳定 id（存进 AiConfig.provider，勿随意改名）。
  final String id;
  final String name;
  final String baseUrl;

  /// 选厂商时预填的模型（也是「只填 Key」路径下的默认值）。
  final String defaultModel;

  /// 拉不到实时列表时的兜底。
  final List<String> fallbackModels;
  final String keyPrefix;
  final String keyHint;

  /// 申请 Key 的控制台地址（UI 展示 + 一键复制，不强行打开浏览器）。
  final String consoleUrl;

  /// 本地服务（如 Ollama）不需要真实 Key。
  final bool requiresKey;
}

/// 预置厂商（顺序即 UI 顺序）。
const List<AiVendor> aiVendors = [
  AiVendor(
    id: 'deepseek',
    name: 'DeepSeek',
    baseUrl: 'https://api.deepseek.com/v1',
    defaultModel: 'deepseek-chat',
    fallbackModels: ['deepseek-chat', 'deepseek-reasoner'],
    keyHint: 'sk- 开头；在「API keys」页创建',
    consoleUrl: 'https://platform.deepseek.com/api_keys',
  ),
  AiVendor(
    id: 'zhipu',
    name: '智谱 GLM',
    baseUrl: 'https://open.bigmodel.cn/api/paas/v4',
    defaultModel: 'glm-4-flash',
    fallbackModels: [
      'glm-4-flash',
      'glm-4-air',
      'glm-4-plus',
      'glm-4-long',
      'glm-4v-flash',
    ],
    keyHint: '在「API Keys」页创建（形如 xxxx.yyyy）',
    consoleUrl: 'https://open.bigmodel.cn/usercenter/apikeys',
  ),
  AiVendor(
    id: 'dashscope',
    name: '通义千问',
    baseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1',
    defaultModel: 'qwen-plus',
    fallbackModels: [
      'qwen-plus',
      'qwen-turbo',
      'qwen-max',
      'qwen-long',
      'qwen-vl-plus',
    ],
    keyHint: 'sk- 开头；阿里云百炼控制台创建',
    consoleUrl: 'https://bailian.console.aliyun.com/?tab=model#/api-key',
  ),
  AiVendor(
    id: 'moonshot',
    name: 'Kimi（月之暗面）',
    baseUrl: 'https://api.moonshot.cn/v1',
    defaultModel: 'moonshot-v1-8k',
    fallbackModels: [
      'moonshot-v1-8k',
      'moonshot-v1-32k',
      'moonshot-v1-128k',
    ],
    keyHint: 'sk- 开头；Moonshot 开放平台创建',
    consoleUrl: 'https://platform.moonshot.cn/console/api-keys',
  ),
  AiVendor(
    id: 'siliconflow',
    name: '硅基流动',
    baseUrl: 'https://api.siliconflow.cn/v1',
    defaultModel: 'deepseek-ai/DeepSeek-V3',
    fallbackModels: [
      'deepseek-ai/DeepSeek-V3',
      'deepseek-ai/DeepSeek-R1',
      'Qwen/Qwen2.5-72B-Instruct',
      'Qwen/Qwen2.5-7B-Instruct',
    ],
    keyHint: 'sk- 开头；「API 密钥」页创建',
    consoleUrl: 'https://cloud.siliconflow.cn/account/ak',
  ),
  AiVendor(
    id: 'openai',
    name: 'OpenAI',
    baseUrl: 'https://api.openai.com/v1',
    defaultModel: 'gpt-4o-mini',
    fallbackModels: [
      'gpt-4o-mini',
      'gpt-4o',
      'gpt-4.1-mini',
      'o4-mini',
    ],
    keyHint: 'sk- 开头；需要能访问 api.openai.com',
    consoleUrl: 'https://platform.openai.com/api-keys',
  ),
  AiVendor(
    id: 'ark',
    name: '火山方舟',
    baseUrl: 'https://ark.cn-beijing.volces.com/api/v3',
    defaultModel: 'doubao-1-5-pro-32k-250115',
    fallbackModels: [
      'doubao-1-5-pro-32k-250115',
      'doubao-1-5-lite-32k-250115',
      'doubao-1-5-vision-pro-32k-250115',
    ],
    keyHint: '方舟控制台「API Key」创建；模型也可填接入点 ID（ep-…）',
    consoleUrl: 'https://console.volcengine.com/ark/region:ark+cn-beijing/apiKey',
  ),
  AiVendor(
    id: 'ollama',
    name: 'Ollama 本地',
    baseUrl: 'http://localhost:11434/v1',
    defaultModel: 'qwen2.5:7b',
    fallbackModels: [
      'qwen2.5:7b',
      'llama3.1:8b',
      'gemma2:9b',
      'deepseek-r1:7b',
    ],
    requiresKey: false,
    keyHint: '本地服务无需 Key，留空即可（需先在电脑上 ollama serve）',
  ),
];

/// 按 id 找厂商；未知/空返回 null（= 自定义服务）。
AiVendor? aiVendorById(String? id) {
  if (id == null || id.isEmpty) return null;
  for (final v in aiVendors) {
    if (v.id == id) return v;
  }
  return null;
}

/// 按接口地址反查厂商（兼容老配置：旧版只存了 baseUrl）。
AiVendor? aiVendorByUrl(String? url) {
  final target = normalizeBaseUrl(url ?? '');
  if (target.isEmpty) return null;
  for (final v in aiVendors) {
    if (normalizeBaseUrl(v.baseUrl) == target) return v;
  }
  return null;
}

/// 归一化接口地址：去空白、去尾部斜杠（比较与拼接共用）。
String normalizeBaseUrl(String url) {
  var v = url.trim();
  while (v.endsWith('/')) {
    v = v.substring(0, v.length - 1);
  }
  return v;
}
