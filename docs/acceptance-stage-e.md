# 第 E 阶段验收清单：通过 Apple 登录、云端书库、删除账号

对应 `book-centered-design.md` 第 4.1–4.3、11、12、13 节的 E 行。代码在分支 `claude/stage-e-accounts-9bd408`。后端测试、App 单元测试和 UI 测试都在模拟器里跑过（见文末）。下面是要你自己做的设置，以及只有真机才能验的部分。

## 做了什么

- **登录是可选的**。不登录时和以前完全一样：书架只在这台手机上，什么都不上传（4.1）。
- **设置 → 账号**：没登录时是"通过 Apple 登录"，点进去是登录页：登录的好处、服务器上存什么、"不登录也能用全部核心功能"。登录后显示"已通过 Apple 登录"、书架同步状态、"退出登录"、"删除账号"。
- **不要名字和邮箱**：登录时不请求任何 scope。服务器只存 Apple 用户 ID 的哈希。
- **云端书库**：登录后这台手机上的书都会上传；以后每次存书、改名、删书、读完一本，都会在 2 秒后同步。打开 App、回到 App 时也会同步。另一台用同一个 Apple ID 登录的设备会把书拉下来。同一本书以最后一次修改为准。
- **服务器上存的**（4.3）：每本书的书名、ISBN、每页文字、音效方案、"不对"反馈、封面小图。只有本人能看到。读书时听到的文字（朗读记录）不上传。删掉的书只留一个"已删除"标记（书的 ID 和时间，没有内容），好让其他设备也删掉。
- **共享方案不受影响**：书的文字只在 `shelf_books` 表里，跨用户分享的 `book_pages` 仍然只有哈希和音效选择。
- **删除账号**（App Store 5.1.1(v)）：先弹出说明页——会从服务器删掉什么、什么会保留、分享出去的方案为什么保留。确认后删掉账号、云端书库、所有设备的登录状态，并撤销 Apple 授权；这台手机上的书留在手机上，和没登录时一样。
- **退出登录**：这台手机上的书保留、不再同步；服务器上的书也保留，再次登录就能找回。
- **Apple ID 停止授权时**（在 iOS 设置里对 PageChime 选"停止使用 Apple ID"）：下次打开 App 自动退出登录。
- **为家庭（G 阶段）留好了结构**：书放在"书架"（`shelves`）上，每个账号有一个 `personal` 书架；家庭就是 `kind = 'family'` 的书架加更多成员（`shelf_members`），现有的表和数据都不用迁移。

## 你要做的设置（上线前）

### 1. Apple Developer：打开 Sign in with Apple

1. 登录 [Apple Developer](https://developer.apple.com/account) → Certificates, Identifiers & Profiles → Identifiers。
2. 打开 App ID `com.cliffdao.pagechime`，勾选 **Sign In with Apple**（选 "Enable as a primary App ID"），保存。
3. Xcode 用自动签名（`CODE_SIGN_STYLE: Automatic`），下次真机构建会自动更新描述文件。如果构建报错说描述文件不含这个 entitlement，在 Xcode 的 Signing & Capabilities 里点一下 "Try Again" 或重新选一下 Team。
4. `project.yml` 已经加了 entitlement（`PageChime/PageChime.entitlements`，`com.apple.developer.applesignin = [Default]`），运行 `xcodegen generate` 后生效。

### 2. 创建 Sign in with Apple 私钥（.p8）

用于删除账号时撤销 Apple 授权。没有它，删除账号照样删掉所有数据，只是不撤销授权（服务器日志会写 `revoke skipped`）。**上线前一定要配好**，审核要求删除账号时撤销。

1. Certificates, Identifiers & Profiles → **Keys** → "+"。
2. 起个名字（比如 PageChime Sign in with Apple），勾选 **Sign in with Apple**，点 Configure，Primary App ID 选 `com.cliffdao.pagechime`，保存，Continue，Register。
3. 下载 `AuthKey_XXXXXXXXXX.p8`（只能下载一次，妥善保存，**不要放进仓库**）。记下页面上的 **Key ID**（10 位）。
4. Team ID 是 `GY7SG2DH82`（已经在 `wrangler.toml` 的 `APP_ID` 里，服务器会自动取；不需要单独设置）。

### 3. 把私钥放进 Worker secrets

在 `backend/` 里运行（这几步会改 Cloudflare 上的设置，所以留给你做）：

```bash
npx wrangler secret put APPLE_SIGNIN_KEY < ~/Downloads/AuthKey_XXXXXXXXXX.p8
```

```bash
npx wrangler secret put APPLE_SIGNIN_KEY_ID
```

（第二条会提示输入，粘贴 Key ID。）可选：`APPLE_TEAM_ID`，默认取 `APP_ID` 的前缀，一般不用设。

本地调试想测撤销，把同样三项写进 `backend/.dev.vars`（多行的 .p8 内容用双引号括起来，换行写成 `\n`）。

### 4. 部署后端

`wrangler.toml` 新加了一个 D1 绑定 `ACCOUNTS`，用的还是同一个数据库 `pagechime-gaps`，表在第一次用到时自动建，不用手动迁移。

```bash
cd backend && npx wrangler deploy
```

部署后可以看一眼：`npx wrangler d1 execute pagechime-gaps --remote --command "SELECT name FROM sqlite_master WHERE type='table'"`，第一次有人登录后会出现 `accounts`、`account_devices`、`shelves`、`shelf_members`、`shelf_books`。

### 5. App Store Connect

- **隐私标签**：现在多收集了"用户 ID"（Apple 用户 ID 的哈希，用于 App 功能、与身份关联）和"其他用户内容"（书架上的书：文字、音效方案、封面小图，用于 App 功能、与身份关联，不用于追踪）。不收集姓名和邮箱。
- **隐私政策**：写清登录是可选的、云端书库存什么、保存到删除这本书或删除账号为止、在 App 内设置 → 账号 → 删除账号可以删除（第 11 节的欧盟/英国要求）。
- **审核备注**：写一句"设置 → 账号 → 删除账号"可以在 App 内删除账号。

## 真机验收（模拟器做不了）

模拟器里没法真正走 Sign in with Apple（没有登录 Apple ID 的系统弹窗、也没有 App Attest），下面都要在真机上做。需要两台设备（iPhone + iPad，或两台 iPhone）登录**同一个 Apple ID**；再有一个别的 Apple ID 更好。

### 准备

1. 做完上面第 1 步（App ID 打开 Sign in with Apple）。第 2、3 步可以先不做，最后一节专门测撤销。
2. 用部署好的后端（Release 指向 workers.dev），或者本地 `npx wrangler dev --ip 0.0.0.0 --port 8787` 并把 Debug 地址改成 Mac 的 `.local` 名字。
3. 装到两台设备上。

### 不登录

- [ ] 新装的 App 不登录：拍书、读书、书架、重读都和以前一样，没有任何地方要求登录。
- [ ] 设置 → 账号 下面写着"可选。登录后换手机书架也不会丢。不登录也能用全部功能。"

### 登录

- [ ] 设置 → 账号 → 通过 Apple 登录：页面说清好处、服务器上存什么、"不登录也能用全部核心功能"。
- [ ] 点 Apple 按钮：系统弹窗**不要求**共享名字和邮箱，Face ID 后回到设置，显示"已通过 Apple 登录"，书架"已同步"。
- [ ] 在弹窗里点取消：留在登录页，没有报错。
- [ ] 关掉网络再点登录：页面提示"连不上 PageChime，请检查网络"，按钮不可点；开网后几秒内恢复。

### 云端书库

- [ ] 设备 A 登录前已有 2–3 本书。登录后，设备 B 登录同一个 Apple ID：几秒内书架上出现这几本书，有封面，点开直接"N 页已就绪"、不调用 AI，能直接读，音效和跟页正常。
- [ ] 设备 B 上改一本书的名字；回到设备 A（切到后台再回来）：书名变了。
- [ ] 设备 A 上删一本书；设备 B 回到前台：这本书消失。
- [ ] 设备 A 拍一本新书；设备 B 回到前台：新书出现。
- [ ] 在书里标一个"不对"的音效；另一台设备读这本书时，这里也不再响它。
- [ ] 读的时候飞行模式：读书完全不受影响；关掉飞行模式回到前台后，设置里显示"已同步"。
- [ ] 用另一个 Apple ID 登录第三台设备：看不到前两台的书。

### 退出登录

- [ ] 设备 B 退出登录：提示"这台手机上的书会留在手机上，不再同步……"。确认后书还在。之后在 B 上加的书不会出现在 A 上。
- [ ] B 再登录：A 的书都回来，B 退出期间加的书也上传了。

### Apple ID 停止授权

- [ ] 在 iPhone 设置 → Apple ID → 登录与安全 → 通过 Apple 登录 → PageChime → 停止使用：回到 App 后自动退出登录，书还在手机上。

### 删除账号

- [ ] 设置 → 账号 → 删除账号：弹出说明页，列出会删掉什么、什么会保留，说明分享出去的方案为什么保留。点取消什么都不变。
- [ ] 确认删除：回到设置显示"通过 Apple 登录"（已退出）；这台手机上的书都还在。
- [ ] 另一台设备回到前台：自动退出登录，书也还在那台设备上。
- [ ] 用同一个 Apple ID 再登录：是一个全新的空书架（只有这台手机上现有的书会上传）。
- [ ] 没网时点删除：提示"没能删除账号，请检查网络后再试"，仍然是登录状态。

### 撤销 Apple 授权（做完第 2、3 步之后）

- [ ] 配好 `APPLE_SIGNIN_KEY` 和 `APPLE_SIGNIN_KEY_ID` 并部署后，**重新登录一次**（服务器要在登录时用一次性的授权码换一个 refresh token，才能在删除时撤销；配私钥之前登录的账号删除时会跳过撤销）。
- [ ] 删除账号后，到 iPhone 设置 → Apple ID → 通过 Apple 登录：PageChime 不在列表里了。
- [ ] `npx wrangler tail` 里能看到 `account deleted; apple access revoked`。没配私钥时是 `revoke skipped`。

## 已知限制和后续

- 同一本书在两台设备上同时改，以最后一次修改为准，不合并。
- 删掉的书留下的"已删除"标记（没有内容）目前不清理。
- 配私钥之前登录的账号，删除时撤销会被跳过（数据照样删）。如果在上线前就配好私钥，不会有真实用户遇到。
- 没有接 Apple 的服务器到服务器通知（用户在 Apple 那边删除 Apple ID 或停止授权时由 Apple 通知服务器）。App 打开时会检查授权状态，已经能覆盖"停止授权"；要接的话需要在 Apple Developer 里配一个通知网址。
- 家庭（G）、读后改进的转写文字（F）要在 `backend/src/accounts.ts` 的 `deleteAccount` 里加上各自数据的删除。

## 模拟器里跑过的测试

- 后端：`cd backend && npm test`（新增 `test/accounts.test.mjs` 17 个，含 Apple 令牌验证、client secret 签名、登录、设备关联、退出、书库同步、权限隔离、删除和撤销/跳过撤销），`npx tsc --noEmit` 通过。
- App 单元测试：`PageChimeTests/AccountTests.swift`（登录上传、另一台设备的书拉下来、删除同步、改名上传、没登录什么都不传、服务器说已退出、删除账号保留本机的书、删除失败保持登录、Apple 停止授权自动退出、开发会话设备固定）。
- UI 测试：`PageChimeUITests/AccountUITests.swift`（登录页说明、删除账号的说明页和取消/确认、退出登录），以及原有的设置相关 UI 测试。
