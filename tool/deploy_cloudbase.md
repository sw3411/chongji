# 宠迹 CloudBase 部署手册

> 适用：`lib/core/cloud/cb_client.dart` + `cb_space_sync.dart`（已并入代码，未配置时隐藏入口）

## 前置条件

- 腾讯云账户余额 ≥ 39.9 元（个人版月费）
- 已安装 WorkBuddy 的 CloudBase 连接器（或 tcb CLI）

## 一步开通（WorkBuddy 侧）

告诉我「充值好了」，我会依次执行：

1. **创建环境**：`manageEnv(create, alias=chongji, packageId=baas_personal, region=ap-shanghai)` ≈ 1 分钟
2. **开登录方式**：`manageAppAuth(patchLoginStrategy, {anonymous: true, phone: true})`
   - 匿名：设备一号一用户，零门槛
   - 手机验证码：走 CloudBase 默认短信通道，无需自配签名/模板
3. **建集合 + 索引**（writeNoSqlDatabaseStructure）：

| 集合 | 字段 | 索引 |
|---|---|---|
| `families` | code, petId, petName, version, updatedAt, updatedBy, ownerId, members[] | code 唯一索引 |
| `family_keyrings` | code, wrapped{pass,recovery}, ownerId | code 唯一索引 |

4. **权限设置**（managePermissions）：两个集合均设为「仅创建者可读写」——
   家庭文档以 ownerId 判断；成员共写通过邀请加入后服务端 `_openid` 规则放宽（见下方安全规则）
5. **填 envId**：把 `lib/core/cloud/cb_client.dart` 里的 `CHONGJI_ENV_ID` 替换为实际环境 ID（一次性）

## 数据安全模型（E2E 保留）

```
客户端                          CloudBase 云端
──────                          ─────────────
dataKey(随机256bit) ──加密──→  spaces/{code}/data.enc     （密文，云端零知识）
     │                          spaces/{code}/img/*.enc    （密文）
     ├─密码包裹──────────→      family_keyrings.wrapped.pass
     └─恢复码包裹────────→      family_keyrings.wrapped.recovery
                                
families 文档（明文元数据：邀请码/petName/成员昵称/版本）
  → 服务端可校验「邀请码是否存在」「密码是否正确」
  → 不含任何健康/消费/照片内容
```

## 邀请码格式（与 TOS 版兼容）

`CJINV1-` + base64url(`{e: "cloudbase", b: envId, c: code, p: passphrase}`)

- e 字段区分后端：`cloudbase` = 新链路；其他值 = 旧 TOS 链路（向后兼容）

## 认证流（App 端已实现）

```
匿名登录:  POST /auth/v1/signin/anonymously (x-device-id: 设备ID)
发验证码:  POST /auth/v1/verification {target: ANY, phone_number: "+86 1xx..."}
验证+登录: POST /auth/v1/verification/verify → verification_token
           POST /auth/v1/signin {verification_token}
Token 续期: POST /auth/v1/token {grant_type: refresh_token}（自动，提前5分钟）
```

## 同步流（App 端已实现）

```
创建家庭: keyring写入 → families文档(v=1) → 快照/图片密文上传 → 本机绑定
加入家庭: 服务端校验code存在 → 解keyring(密码/恢复码) → 拉快照落库 → 成员自登记
日常同步: 查families.version → 高于本地则拉 → 本地有改动且可写则推（version+1）
```

## 用量预估（个人版额度内）

- 家庭数×每家庭(1快照+照片) ≈ 3GB 存储：约可存 6000 张压缩照片（1600px/JPEG82 ≈ 500KB）
- 调用：单用户日同步 20 次 × 30 天 × 5 人 ≈ 3000 次/月，远低于 20 万次额度
- 200 注册用户额度：家人邀请制，足够

## 待环境就绪后的验证清单

- [ ] 匿名登录拿到 sub
- [ ] 手机验证码收发 + 登录
- [ ] 创建家庭 → 邀请码生成
- [ ] 第二台设备/模拟器凭码加入 → 快照+图片落地
- [ ] 双端各改一条记录 → 互拉互推（LWW）
- [ ] 成员角色变更（manage→edit→view）权限生效
- [ ] 忘密码 → 恢复码找回 dataKey
