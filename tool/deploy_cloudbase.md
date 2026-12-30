# 宠迹 CloudBase 部署手册（v2 · 已开通）

> ⚠️ **2026-12-24 变更**：旧环境 `chongji-d7gfdrarq2e6f3220` 到期后已销毁（数据不可恢复）。现用环境 `chongji-sw-d8gaeo8f4362b6efc`（ap-shanghai，体验版，2026-12-24 重建，到期 2027-06-24，匿名+邮箱验证码+用户名密码；自带短信通道 2026-11 已下线），`cb_client.dart` 的 `defaultEnvId` 已改为新环境。下文为 2026-10-09 首次部署记录，仅作流程参考。
>
> 环境：`chongji-d7gfdrarq2e6f3220`（ap-shanghai，个人版，2026-10-09 开通，到期 2026-11-09）
> 代码：`lib/core/cloud/cb_client.dart` + `cb_space_sync.dart`（envId 已填入）

## ✅ 已完成（2026-10-09）

1. **环境创建**：chongji-d7gfdrarq2e6f3220（个人版 39.9/月，500QPS / 3GB / 200 用户 / 20 万次调用）
2. **登录方式**：匿名 ✓ 手机验证码 ✓（默认短信通道，无需配签名模板）
3. **PG 表结构**（迁移 20261009040000 / 20261009041500 / 20261009043100）：

| 表 | 列 | 说明 |
|---|---|---|
| `families` | code(PK), pet_id, pet_name, version, updated_at, updated_by, owner_uid, members(jsonb), **data_enc(bytea)**, image_count | 元数据 + E2E 快照密文 |
| `family_keyrings` | code(PK→families), wrapped(jsonb), owner_uid | 密码/恢复码包裹的 dataKey |
| `family_images` | (code,name) PK, bytes(bytea) | 图片密文 |

索引：idx_families_owner / idx_families_pet；RLS：初始为全放开；执行 `cloudbase/migrations/20261230000000_harden_rls.sql` 后按成员/本人/好友收紧，见 `cloudbase/README.md`。

## ⚠️ 已知问题（平台侧）

**PostgREST schema cache 延迟**：REST API（`/v1/rdb/rest/*`）暂看不到新增列/表（db-side-probe 行、data_enc 列已确认写入 PG，管理端直查可见；REST 报 schema cache 旧）。平台缓存无手动刷新入口，预期小时级自愈。若 24h 后仍复现，提交工单：https://console.cloud.tencent.com/worksheet

**验证脚本**：`/tmp/cb_token.txt` 有探针 token；重跑验证：

```bash
python3 - <<'EOF'
import urllib.request, json
base = 'https://chongji-d7gfdrarq2e6f3220.api.tcloudbasegateway.com'
op = urllib.request.build_opener(urllib.request.ProxyHandler({}))
tok = json.loads(op.open(urllib.request.Request(base+'/auth/v1/signin/anonymously',
    data=b'{}', headers={'Content-Type':'application/json','x-device-id':'verify'}), timeout=15).read())['access_token']
r = op.open(urllib.request.Request(base+'/v1/rdb/rest/families?select=code&limit=3',
    headers={'Authorization':f'Bearer {tok}'), timeout=15)
print(r.read().decode())
EOF
```
看到 `db-side-probe` 即缓存已刷新，可跑完整链路。

## 架构（最终：PG bytea，弃用对象存储）

```
App（E2E 加密不变）
 ├─ dataKey ──加密快照──→ families.data_enc (bytea, base64 经 REST)
 ├─ dataKey ──加密图片──→ family_images.bytes
 ├─ 密码/恢复码包裹 ────→ family_keyrings.wrapped
 └─ 邀请码 CJINV1-{e:cloudbase, b:envId, c:code, p:pass}
云端只见密文 + 家庭元数据（code/petName/成员昵称/版本）
```

为何弃用 PG Storage（对象存储）：新环境 anon 无法建桶（RLS/网关限制），官方文档确认 pgstore 须先建桶但 API 建桶链路对新环境不通。bytea 方案 3GB 容量对家庭数据绰绰有余（6000 张压缩照片），且事务一致。

## App 侧接线（下一步，代码已就绪待 UI）

1. `providers.dart` 注册 `cbClientProvider` / `cbSpaceSyncProvider`（懒加载）
2. 设置页加「云服务登录」区块：匿名一键登录 / 手机验证码（`cb_client.dart` 已实现全流程含 token 自动续期）
3. `family_page.dart` 分流：`CloudBaseConfig.configured` 时走 `CbSpaceSync`（创建/加入/同步），否则回落 TOS 手动配置
4. 迁移：已有 TOS 空间可保留（endpoint 字段区分 `cloudbase` / TOS 地址）

## 认证流（已实现于 cb_client.dart）

```
匿名:   POST /auth/v1/signin/anonymously (x-device-id)
短信:   POST /auth/v1/verification {target:ANY, phone_number}
登录:   POST /auth/v1/verification/verify → verification_token → /auth/v1/signin
续期:   POST /auth/v1/token {grant_type:refresh_token}（提前 5 分钟自动）
```

## 验证清单（缓存恢复后）

- [ ] REST 可见 data_enc 列与 family_images 表
- [ ] 匿名登录 → 创建家庭 → data_enc 落库
- [ ] 第二设备凭邀请码加入 → 快照解密落库 → 成员自登记
- [ ] 双端互改 → LWW 同步
- [ ] 手机验证码真实收发
- [ ] 删除探针数据（families: db-side-probe, probe-e2e-*）
