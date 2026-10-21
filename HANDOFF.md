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
3. **URL query 编码铁律**（踩过三连坑）：Dart `encodeQueryComponent` 是 form-style（空格→`+`、字面+→`%2B`）。全部查询走 `cb_client.dart` 的 `_encQuery()` 单一实现，勿自建编码
4. **图片存储**：不走 COS（那条链路是死代码），全部 base64 入 PG（家庭密文/社交明文压缩至 1080px）

## 云端环境

- 腾讯云 CloudBase，环境 ID `chongji-d7gfdrarq2e6f3220`
- PostgREST 网关：`https://chongji-d7gfdrarq2e6f3220.api.tcloudbasegateway.com/v1/rdb/rest/`
- 认证：匿名 signIn（sub 即身份）；手机号验证码用于跨设备找回
- 蛇形列名（REST 层）↔ 驼峰键（App 层），转换在 `_pgFromDb/_pgToDb`
- 迁移后 schema cache 有 2-3 分钟延迟，新表/新列立刻查会 400——等一会再验

## 构建与验证

```bash
export PATH="/Users/luckincoffee/Documents/flutter/bin:$PATH"
cd /Users/luckincoffee/Documents/MyProject/chongji
flutter analyze --no-pub     # 0 issue 才继续
flutter test                 # 124 项，必须全绿
flutter build apk --release  # 产物在 build/app/outputs/flutter-apk/
```

注意：本机代理环境需 `env -u http_proxy -u https_proxy -u all_proxy -u HTTP_PROXY -u HTTPS_proxy -u ALL_PROXY` 前缀。

## 约定（改代码前再读一遍）

- 表单有 `FormExitGuard` 未保存离开保护（快照对比），勿重复造轮子
- 删除操作必须确认弹窗；写操作涉及 sync 判定字段（members 等）必须 bump version
- 手机号入库统一无空格格式（`+86138...`）
- 输入限长：标题 100 / 备注 2000 / 评论 500
- 最新可用 APK 命名规则：`chongji-<主题>-<月日>.apk`（当前 `chongji-ui-1815.apk`）
- 历史经验教训见 WorkBuddy workspace 记忆库（`.workbuddy/memory/2026-10-1*.md`），含 12 轮 QA 的踩坑记录

## 当前状态（2026-10-21）

- 功能全部完成；124 测试绿；待真机双机验收（见 ACCEPTANCE.md）
- 待办池：微信登录（用户搁置）、feed 分页、通知查询 N+1 优化（量级豁免）
