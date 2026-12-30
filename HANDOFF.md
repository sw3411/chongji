# 宠迹（Chongji）· 项目交接说明

> 给 AI 工具/新协作者的上下文注入文档。读完本文件即可开始工作。

## 一句话

家庭宠物健康管理 App（Flutter · Android），双人家庭场景：健康档案 + AI 饮食建议 + 时刻（照片时间线）+ 消费账本 + 家庭加密同步 + 社交层（好友/动态圈/点赞评论）。

## 项目地址

```
/Users/luckincoffee/Documents/MyProject/chongji/
```

云端数据库迁移 SQL（另一个位置，14 个文件按时间序）：
```
/Users/luckincoffee/WorkBuddy/2026-10-09-10-39-42/cloudbase/migrations/
```

## 阅读顺序（推荐）

| 顺序 | 文件/目录 | 作用 |
|---|---|---|
| 1 | `README.md` | 项目自述 |
| 2 | `ACCEPTANCE.md` | 双机验收清单（25 项，含全部功能点索引） |
| 3 | `lib/app/router.dart` | **全部路由**——快速理解页面地图 |
| 4 | `lib/app/theme.dart` | 设计 token（颜色/圆角/字体/输入框与按钮主题） |
| 5 | `lib/shared/widgets/common.dart` | 公共控件（FormSection/FormSaveBar/SelectChip/EmptyView/PageScaffold/FormExitGuard…） |
| 6 | `lib/core/cloud/` | 云端核心，三件套必读：`cb_client.dart`（REST 封装+**编码规则**）→ `cb_space_sync.dart`（家庭 E2E 同步）→ `cb_social.dart`（社交层） |
| 7 | `lib/features/` | 页面按域分目录：settings/home/health(在 pets 附近)/pets/timeline/expenses/calendar/ai |

## 架构关键决策（改动前必知）

1. **双层数据架构**：
   - 家庭层：端到端加密（E2E），云端只见密文（families.dataEnc + family_images 密文图）
   - 社交层：明文（users/friendships/public_moments/moment_likes/moment_comments/social_images）——用户主动选"朋友/全网"可见才进入此层
   - **两层物理隔离**，社交代码不得触碰 families/family_images
2. **同步规则**：version 乐观锁 + 逐条 LWW 合并（updatedAt）+ 推送前拉齐 + 删除对齐（快照缺席即删，时间上界保护本地新建）
3. **URL query 编码铁律**（踩过三连坑 + 一轮回归）：Dart `encodeQueryComponent` 是 form-style（空格→`+`、字面+→`%2B`）。全部查询走 `cb_client.dart` 的 `_encQuery()` 单一实现，勿自建编码。**并且只能编码一次**：`pgQuery` 曾对 `select` 先编一遍、再被 `_encQuery` 编第二遍（`id,owner_sub` → `id%252Cowner_sub`），PostgREST 解出 `id%2Cowner_sub` 当列名直接 400——所有显式传 `select` 的社交读接口全挂，而家庭链路因默认 `select=*` 恰好没暴露。回归测试钉在 `test/cb_client_regression_test.dart`。
4. **图片存储**：不走 COS，家庭图与社交图都 base64/bytea 入 PG（家庭密文、社交明文压缩至 1080px）。`CbClient.uploadBytes/downloadUrl/downloadBytes` 与 `TosClient` 是历史链路：前者零调用（真死代码），后者仅剩 `family_page` / `pet_detail_page` 的「旧版对象存储空间」兼容入口还在用。
5. **可见范围决定分层（schema v7 起）**：`Moments` 带 `visibility`（`family`/`friends`/`public`/`private`）+ `social_post_id`。只有 `friends`/`public` 才允许调 `CbSocial` 发布；`family`/`private` 绝不出家庭加密层。编辑改可见范围 / 删除时刻会联动撤回云端动态（撤回失败有 toast）。旧行/旧快照缺字段时 `fromJson` 兜底 `family`/null。
6. **本地库 schema = 7**（`app_database.dart`，v6→v7 用 `addColumn`）；**备份格式 = 2**（`AppInfo.backupVersion`，v2 起含用药计划/打卡与 AI 会话，且导出剔除 `familyPass`/`deviceIdentity`；v1 文件仍可恢复）。改 schema 必须跑 `dart run build_runner build --delete-conflicting-outputs`，别手改 `app_database.g.dart`。

## 云端环境

- 腾讯云 CloudBase，环境 ID `chongji-sw-d8gaeo8f4362b6efc`（ap-shanghai，体验版，2026-12-24 重建，到期 2027-06-24；旧环境 `chongji-d7gfdrarq2e6f3220` 到期已销毁）
- PostgREST 网关：`https://chongji-sw-d8gaeo8f4362b6efc.api.tcloudbasegateway.com/v1/rdb/rest/`
- 认证：匿名 signIn（sub 即身份）；**邮箱验证码**（默认）或用户名密码用于跨设备找回。自带短信通道 2026-11 已下线，手机号收不到验证码
- 换登录账号后 sub 会变：`CbSpaceSync._adoptIdentity` 在下次同步时把成员表的旧身份换成新身份，角色不变。执行云端加固后旧身份的行不可见，只能重新登记为普通成员，所以**主人要先换好邮箱账号并同步一次，再执行加固 SQL**
- 蛇形列名（REST 层）↔ 驼峰键（App 层），转换在 `_pgFromDb/_pgToDb`
- 迁移后 schema cache 有 2-3 分钟延迟，新表/新列立刻查会 400——等一会再验

## 构建与验证

```bash
export PATH="/Users/luckincoffee/Documents/flutter/bin:$PATH"
cd /Users/luckincoffee/Documents/MyProject/chongji
flutter analyze --no-pub     # 0 issue 才继续
flutter test                 # 147 项，必须全绿
flutter build apk --release  # 产物在 build/app/outputs/flutter-apk/
```

注意：本机代理环境需 `env -u http_proxy -u https_proxy -u all_proxy -u HTTP_PROXY -u HTTPS_proxy -u ALL_PROXY` 前缀。

## 约定（改代码前再读一遍）

- 表单有 `FormExitGuard` 未保存离开保护（快照对比），勿重复造轮子
- 删除操作必须确认弹窗；写操作涉及 sync 判定字段（members 等）必须 bump version
- 手机号入库统一无空格格式（`+86138...`）
- 输入限长：标题 100 / 备注 2000 / 评论 500
- 最新可用 APK 命名规则：`chongji-<主题>-<月日>.apk`（当前 `chongji-ai-1021.apk`）
- 历史经验教训见 WorkBuddy workspace 记忆库（`.workbuddy/memory/2026-10-1*.md`），含 12 轮 QA 的踩坑记录

## 2026-12-30 稳定性与权限修复（以此为准，旧条目有出入时忽略旧条目）

- **同步**：推送用 `version=eq.N` 条件更新（`pgCompareAndSet`），被抢先则重新拉取合并再推；同一家庭的同步排队执行。离线修改在**拉取之前**判断，拉取后再用 `localAheadOf` 比内容补推。
- **删除只认墓碑**：快照里缺席不等于删除（可能只是本机还没推送），不要恢复旧的「删除对齐」。
- **「仅自己」的时刻**在家庭快照里只是空墓碑，家人看不到内容。
- **配对码** `123456-ABCD-EFGH`：前 6 位定位，后 8 位从不上传。旧 6 位码不再支持，家人需一起升级。
- **云端权限**：加固 SQL 在 `cloudbase/`，需手动执行；App 先调 `/rpc/chongji_*`，函数不存在（404）时退回直接读写表，执行前后都能用。
- **`ensureWritable` 不等网络**：只查本机角色，同步在后台跑。
- **提醒**：`rescheduleAllReminders` 在启动、跨天回前台时续排（用药通知只预排 7 天）。
- **时间**：写云端一律带时区（UTC），`CbSocial` 读出时转本地时间。

## 当前状态（2026-10-21）

- 功能完成；161 测试绿；`flutter analyze` 0 issue；待真机双机验收（见 ACCEPTANCE.md）
- **2026-10-21 第三批（AI 配置简化）**：
  - 新增 `lib/core/ai/ai_vendors.dart`：8 家厂商目录（DeepSeek / 智谱 GLM / 通义千问 / Kimi / 硅基流动 / OpenAI / 火山方舟 / Ollama 本地），每家带 baseUrl、默认模型、离线回退模型清单、Key 申请地址、是否需要 Key；`aiVendorByUrl` 兼容旧配置（只有 baseUrl 也能反查）
  - `AiClient.listModels()`：`GET {baseUrl}/models` 实时拉模型（实测 7 家云厂商均支持），兼容 OpenAI/Ollama/裸数组等响应格式，过滤 embedding/语音/图像；失败回退预置清单并给可读原因（401→Key 无效、404→手动填写）
  - AI 设置页重做：**选厂商 → 只填 Key → 测试连接（通过即自动保存）**；模型支持点选/搜索/手动填写/刷新；显示延迟与模型回复；「复制申请地址」一键复制；自定义服务可手填地址+模型
  - `AiConfig` 增加 `provider`（落库、旧配置自动按地址推断）；`isReady` 增加「模型不能为空」、本地服务免 Key；修复 `aiServiceProvider` 用 `ref.read` 导致改配置需重启才生效
- **2026-10-21 第二批（备份安全 / 时刻↔社交联动 / 表单精致化）**：
  - 备份 v2：补入用药计划与打卡、AI 会话；导出剔除 `familyPass`/`deviceIdentity`（此前备份转发即泄露家庭密码）；覆盖恢复会保留本机身份与家庭密码；`buildPayload()` 抽成公开方法（恢复前回滚备份复用）
  - 通知冷启动：接上 `getNotificationAppLaunchDetails()`，payload 处理抽成 `NotificationService.handlePayload()`（冷/热启动同一套路由）；`ErrorWidget` 兜底底色跟随深色模式
  - 时刻↔社交联动（schema v7 + 备份兼容）：`visibility`/`social_post_id` 落库；编辑回填可见范围；改「家庭/仅自己」或删除时刻会撤回云端动态；>3 张图时明确提示「动态圈只展示前 3 张」；新建分支透传两字段（原本会把 friends/public 落回 family）
  - 表单精致化：输入框改「瓷白薄板 + 发丝线 + 1.5px 聚焦线」、光标/选区跟随主色（不再系统蓝）、hint 对比度提到 ~3.3:1；`SelectChip` 去投影/统一圆角与最小高（全仓 13 处自动生效）；`FormSection` 支持可选 subtitle；新增 `FormDateField`、`UnitInput`（¥ 前缀 / kg 后缀）；三个表单页日期与数字输入统一；`FormSaveBar` 加极轻悬浮；修掉保存中转圈在主色底上不可见的问题
  - 客户端基建：`pgQuery` 支持 `offset`（分页）；`pgUpdateWhere/pgDeleteWhere` 返回受影响行数（`Content-Range`，为版本 CAS 铺路）；错误信息带服务端 message；删除路径补 401 会话过期处理；`restoreOnce()` 修掉「冷启动恢复会话未完就先匿名登录」的竞态
- 2026-10-21 第一批（回归修复）：
  - **P0 社交层两连**：① `pgQuery` 对 `select` 双重编码 → 全部 400；② `pendingRequests` select 了不存在的 `requester_name` → 好友申请/红点永远空。两处均加回归测试
  - 取消点赞误删该动态所有人的赞；`deleteMoment` 补归属校验（不再误清他人评论/赞）
  - `feed('friends')` 改服务端过滤（`visibility=in.(...)&owner_sub=in.(...)`），不再全量拉后本地过滤
  - `requestFriend` 双 `or=` 改 `or(and, and)`（反方向已有申请会漏判）
  - 编辑记录不再覆盖 `createdAt`（repo 层以库内值为准；表单一直传 `DateTime.now()`）
  - 年账单「最大的一笔」按金额取最大；月均复用 `StatisticsService.monthlyAverage`；金额统一 `Money.format`（<1 元不再显示 ¥0）
  - 补 `ensureWritable`：饮食偏好、用药打卡/增删、首页一键完成到期（只读成员不再「写得进、同步丢」）
  - family 页：空密码不再拼 `CJINV1` 邀请码（改走 6 位配对码）、不把空串写回密码本、退出家庭文案与 `leaveSpace` 真实行为对齐
  - 首页空态「添加宠物」按钮从禁用改为可点；AI 洞察卡 `_at!` 崩溃；社交圈错误态/重试/评论数校准/列表复用错态；隐私文案与现状对齐、AI 对话错字等
- 注意：部分文件经 `dart format`（Dart 3.8 tall style），diff 里含纯格式化改动，审阅用 `git diff -w`。
- 待办池（按优先级）：
  1. feed 分页 UI（`pgQuery` 已支持 offset，`CbSocial.feed` 与动态圈列表还没接）
  2. 推送 version 仍无 `version=eq.N` 前置条件（`pgUpdateWhere` 已能返回 0 行，可据此做 CAS 重试）
  3. 家庭同步跨版本字段：跑旧版本的家人设备推送的旧快照会把本地 `visibility/socialPostId` 重置为默认（fromJson 兜底）；v7 前已发布的旧时刻无 `socialPostId`，无法自动撤回（孤儿动态需在动态圈手动删）
  4. 本地库给 `(petId, deletedAt)` / `(updatedAt)` 加索引（`tables.dart` 目前零索引）
  5. 社交/家庭表 RLS 仍是 `USING(true)` + `anon` 全表可读，配合 6 位配对码有爆破面（要改云端迁移）
  6. 微信登录（用户搁置）、通知查询 N+1（量级豁免）、备份不含家庭云绑定（换机需配对码重加，已在 UI 说明）。
