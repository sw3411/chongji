# 宠迹（Chongji）— 宠物健康管理与生活记录 App

> 看见它的每一天：健康、饮食、时刻、消费，一本全记录。

「宠迹」是一款**本地优先**的宠物管理 App：记录猫狗的健康（体重/体型/疫苗/驱虫/就诊/用药）、用 AI 生成每天每餐的喂食计划、用照片时间线记住值得纪念的时刻、把为它花的每一笔钱算清楚。不需要注册登录，数据保存在本机，随时可备份迁移；也能通过「家庭与同步」在家人间端到端加密共享。

支持 Android / iOS，手机竖屏优先，深浅色双主题，界面为简体中文。

## 功能列表

### 首页 · 照片英雄区
- **时刻照片轮播**：直接取该宠物最新的时刻照片（上限 30 张），8 秒自动切换、随时手动滑动；异比例照片「毛玻璃信封盒」过渡（模糊底 + 原图居中渐显，边缘自然融霜）；**下滑视差**——照片以 0.65 倍速慢速跟随内容（paint-only 实现，不伤滚动性能）
- **核心信息坐进照片**：当前体重（Manrope 大数字，**点按直达记体重**）、体型 BCS（点按直达评估）、下次到期事项，白字直排照片底部
- **家人式问候**：「下午好呀，今天是8月27日 星期四，我们的九月 2岁3个月啦」
- **信息流**：今日用药打卡卡（时段圆点一键打卡/撤销，通知栏也能打）→ 体重骤变预警（本地规则：30 天跌>5% 提示就医、涨>8% 提示控食）→ AI 近期关注 → 到期提醒（疫苗/驱虫行尾「已完成」小圆钮，**一键记录今天完成并自动续排下次**）
- **下拉即手动同步**当前宠物（与健康/时刻/账本一致）

### 健康管理
- **宠物档案**：多宠物支持（顶部头像一键切换），物种/品种/生日/性别/绝育/**目标体重**/头像，品种库内置 45+ 常见猫犬种及典型体重区间
- **健康记录**：体重、体型评分（BCS 1-9 图解选择器、九档刻度条可点快捷评估）、疫苗、体内/体外驱虫、就诊（**可填本次花费，自动记入账本·医疗并与记录双向关联**）、用药、手术、症状，支持照片与备注
- **体重曲线**：折线图 + **时间窗口切换（3 月/半年/1 年/全部）** + **金色目标体重虚线**，触控查值、最新值端点强调（Apple Health 式）、涨跌着色（红涨绿跌）
- **用药计划**：药名/剂量/每日 1-3 次/起止日期；健康页打卡、首页今日用药卡、**用药提醒通知栏直接「已服药」打卡**（不用打开 App）；桌面小组件同步显示
- **就诊健康卡 / 健康年报**：档案+近 6 次体重+疫苗驱虫+当前用药一页纸，RepaintBoundary 长图分享；年报含四格大数字+照片墙+可选 AI 总结
- **到期推算**：疫苗/驱虫按「最近一次 + 周期」自动算下次；体重/体型满 7 天提醒复测
- **本地通知**：到期前 N 天（可设）+ 当天提醒、生日/到家纪念日祝贺、用药时段提醒、**每日提醒摘要**（定时汇总全部宠物到期事项，预排 7 天）；**点击通知直达对应页面**；权限被拒时引导一键跳系统设置

### AI 饮食计划（核心）
- **饮食偏好**：主食类型（干粮/鲜食/混搭）、品牌、每天餐数、爱吃/不爱吃/过敏源
- **本地热量估算**：`RER = 70 × 体重^0.75 × 阶段系数`，无 AI 时也有参考值
- **AI 生成喂食计划**：日维度（总热量/饮水建议）+ 顿维度（每餐时间/食物/克数/热量），鲜食餐附食材清单与制作步骤；计划按日保存

### AI 能力（预留 API，自行配置）
- **配置零门槛**：设置页「快速填充」一键预填 DeepSeek / 智谱 GLM / OpenAI / Ollama 地址与模型，只剩 Key 要填
- **AI 对话助手**：流式打字机效果（自实现 SSE），思考过程自动折叠；function calling 主动查询本地数据，模型不支持时自动降级；胶囊输入条
- **一句话记录**：「今天带豆豆打了狂犬疫苗花了200」→ 解析成草稿确认入库；**未配置 AI 时自动切本地规则解析**（类型关键词/金额/体重/时间词，8 个单测钉死）
- **健康周报**：汇总近 7 天数据 Markdown 解读，历史保存，AI 对话页直达

### 时刻时间线
- 生日、游玩、美容、到家纪念日、纪念日、日常 6 类时刻，多照片（最多 9 张）
- 单列大图瀑布流 + 粘性月份头 + **类型筛选条**（只显示有记录的类型）+ 无限下滑 + 首次入场交错动画
- 拍照/选图自动读取 EXIF 填充日期与 GPS 地名；**存档自动压缩**（1600px/JPEG82，原文件读完 EXIF 即弃）
- 全屏大图查看，Hero 共享元素转场

### 消费账本
- 8 个分类，可挂具体宠物或"全体"；**就诊记录的花费自动关联入账**（明细带听诊器标记）
- 月度汇总大数字（Manrope）+ **分类占比可点钻取**（点分类行 → 明细只看该类，金额旁带百分数）+ 趋势图 + 月均
- **年度账单**：总支出/笔数/月均/最阔气的一个月 + 分类排行 + 12 月走势 + 最大单笔（皇冠标记），金色仪式感长图分享
- 明细 CSV 导出（带 BOM，Excel 中文友好）

### 家庭与同步（可选）
- **家庭码模型**：主人创建家庭生成邀请码（CJINV1-…），家人凭码加入即共享共管同一宠物；成员自动登记
- 端到端加密直连**你自己的**对象存储（SigV4，无中间服务器）；回到前台自动同步 + 写入防抖推送；首页同步状态点
- AI 对话记录**不**纳入云同步（隐私）

### 数据安全
- AI API Key 存系统钥匙串/Keystore，数据库不落明文
- 单文件 JSON 备份（含图片）、版本校验、恢复前自动回滚；图片清理
- 全部数据本机存储，无账号；云同步为可选项且内容加密

## 设计说明

视觉：**暖阳肉垫 · 琥珀陶釉**（Warm Apricot Terracotta × Sunlit Oat Linen）。

- **主色与仪式色**：陶釉珊瑚橙 `#D96B43`（图标/选中态）+ 深焙陶釉 `#BD532E`（按钮/渐变深端）+ 文字级 `#B54B27`/`#F39B77`（浅/深，WCAG AA 实测）+ **琥珀金 `#D49B3E` 仪式专属**（生日/纪念日/年报/年度账单/用药）
- **双主题与双轨分类色**：浅色 = 暖燕麦纸感画布 `#FAF7F2` + 纯白瓷片（发丝描边构建呼吸感层级）；深色 = 深焙暖炭三档 `#141210/#1E1B18/#282420`，8 色分类徽标深浅双轨提亮校准；涨跌指标采用**健康目标导向语义色**
- **Liquid Glass 元素**（对齐最新 iOS 规范）：底导液态玻璃（blur28 + 饱和度增强 + 悬浮投影）、顶栏滚动感知坍缩（内容上滚时标题收缩 + 玻璃渐现 + 发丝线）、AI 胶囊输入条、照片视差
- **图标 100% Phosphor Duotone**（尺寸三档 16/20/24）；数字 100% Manrope 等宽；圆角三档 token（chip12/field14/card20）
- 全局转场 fade-through（淡入+上浮+微缩放）；按压弹簧回弹（easeOutBack）；动效统一 Motion token（150/250ms easeOutCubic）
- **语义色门面**（`ChongjiPalette`）：页面统一 `context.palette.xxx` 取色，主题调整只动 `theme.dart`
- 大字体（textScaler 1.3）不破版；表单均有**未保存返回保护**（FormExitGuard 快照对比）

## 页面地图

| 页面 | 路由 |
|---|---|
| 引导 | `/onboarding` |
| 首页 | `/home` 照片轮播、核心信息、用药卡、预警、到期、时刻 |
| 健康 | `/health` 体重曲线（窗口切换/目标线）、BCS、用药计划、记录 |
| 健康记录表单 | `/health/record/new`、`/health/record/:id/edit` |
| 就诊健康卡 / 健康年报 | `/health/vetcard`、`/health/yearbook` |
| 时间线 | `/timeline`、`/moment/new`、`/moment/:id/edit`、`/moment/:id/detail` |
| 饮食 | `/diet`、`/diet/preferences` |
| 账本 | `/expenses`、`/expense/new`、`/expense/:id/edit`、`/expenses/yearbook` |
| 宠物 | `/pet/new`、`/pet/:id`、`/pet/:id/edit` |
| AI | `/ai/chat`、`/ai/quick-add`、`/ai/weekly` |
| 设置 | `/settings`、`/settings/ai`、`/settings/backup`、`/settings/family`、`/settings/about` |

底部导航：**首页 / 健康 / ＋（中央爪印钮：健康记录/时刻/消费/AI 一句话，按压光晕）/ 饮食 / 时刻**，液态玻璃悬浮岛。

## 技术栈

| 用途 | 选型 |
|---|---|
| 框架 | Flutter 3.32+ / Dart 3.8 |
| 状态管理 | flutter_riverpod |
| 路由 | go_router（StatefulShellRoute + 中央圆钮 + rootNavigatorKey 通知深链） |
| 数据库 | Drift + sqlite3_flutter_libs（schema v6，迁移自动） |
| 图片 | image_picker + image（EXIF 先读后压缩存档 1600px/JPEG82） |
| 图表 | fl_chart |
| 图标 | phosphor_flutter（Duotone，100% 覆盖） |
| 字体 | Manrope（数字/拉丁，离线打包 3 字重） |
| AI | http（OpenAI 兼容，SSE 流式 + function calling + 本地规则兜底） |
| 通知 | flutter_local_notifications（到期/用药/每日摘要 + 通知栏 action 打卡） |
| 桌面小组件 | home_widget（RemoteViews，点击进 App） |
| 分享 | share_plus（就诊卡/年报/年度账单长图） |
| 云存储 | 纯对象存储 SigV4 直连 + 信封加密（PBKDF2 + AES-GCM） |
| 密钥 | flutter_secure_storage（encryptedSharedPreferences） |

## 项目架构

```
lib/
├── main.dart          ErrorWidget 兜底 / 通知 action 钩子 / 启动任务
├── app/               theme(ChongjiPalette/AppTheme/Motion/转场) / router / app_shell(液态玻璃底导) / providers / image_store
├── core/
│   ├── ai/            ai_client(SSE+tools) / ai_config / ai_prompts / ai_service / quick_add_local(本地规则解析)
│   ├── cloud/         space_sync(信封加密/LWW/家庭码) / tos_defaults
│   ├── constants/     app_info / breeds / bcs
│   ├── notifications/ NotificationService(payload 路由/用药 action/digest 预排)
│   └── utils/         formatters / money(int 分) / system_settings(MethodChannel) / photo_exif
├── data/
│   ├── db/            tables / app_database(schema v6 自动迁移)
│   └── repositories/  pet / health_record / moment / expense / medication / diet / settings / backup
├── domain/
│   ├── models/        pet / health_record / moment / expense / medication / diet_profile / meal_plan / enums
│   └── services/      health_calculator(到期/weightAlert/digest) / diet_calculator / statistics_service（纯函数 + now 注入）
├── features/          onboarding / home / health / timeline / diet / expenses / pets / settings / ai / calendar
└── shared/widgets/    common(PageScaffold/SelectChip/FormSection/FormSaveBar/FormExitGuard/PressScale…) / share_card / photo_viewer / sync_button
```

分层原则：**页面不写业务计算**——到期/预警/摘要走 `HealthCalculator`，热量走 `DietCalculator`，统计走 `StatisticsService`；全部纯函数、`{DateTime? now}` 注入，可直接单测。金额一律 int 分存储。

## 环境要求与运行

- Flutter 3.32+
- Android：Android Studio + Android SDK（minSdk 23）；iOS：Xcode 15+

```bash
cd chongji
flutter pub get
dart run build_runner build --delete-conflicting-outputs   # 生成 Drift 代码（仅开发时）
flutter run
flutter build apk --release        # Android
```

## 测试

```bash
flutter test        # 109 个测试
flutter analyze     # 0 issues
```

覆盖：年龄/生活阶段/体重趋势/下次到期/生日推算、**体重骤变预警**、每日摘要文案、RER 与热量系数、消费统计口径、AI JSON 容错提取、**一句话本地解析（类型/金额/体重/时间词）**、金额精度、数据库往返、云空间同步（LWW/墓碑/加密/邀请码）、**通知打卡 payload**、模型序列化、深浅色组件渲染、**滚动坍缩玻璃层**。

## AI 功能配置

1. 进入「设置 → AI 助手设置」，点「快速填充」选服务商（DeepSeek / GLM / OpenAI / Ollama，地址与模型自动填好）
2. 填 **API Key**（仅存本机钥匙串）→ 点「测试连接」自动保存

隐私：AI 功能会把相关宠物数据发送到**你配置的** API 服务商；不配置则完全不发送（一句话记录自动退到本地规则解析）。

## 权限说明

| 权限 | 时机 |
|---|---|
| 相机 | 仅在拍宠物头像/照片时 |
| 相册 | 仅在选择照片时 |
| 通知 | 开启提醒/摘要/用药提醒时（被拒后可一键跳系统设置） |

## 已知限制与路线图

- AI 计划质量依赖所配模型；弱模型 JSON 输出可能解析失败（已做多级容错 + 本地兜底）
- 通知在 App 被强制结束后由系统调度，Android 部分厂商需允许自启动
- 路线图（不阻塞）：应用锁、可穿戴设备数据、多语言、iPad 双栏
