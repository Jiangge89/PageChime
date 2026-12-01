# App Store Connect 填写清单

上线前在 App Store Connect 里要填的内容（以 duftee 的开发者账号发布，团队 ID GY7SG2DH82），按代码实际收集的数据整理（2026-11-30）。改了服务器存的东西，要同步改这里、`PageChime/PrivacyInfo.xcprivacy` 和 `site/privacy/index.html`。这不是法律意见，正式提交前请人确认。

## 1. App 隐私（隐私标签）

**跟踪（Tracking）**：否。不和其他公司的数据合并，不做广告，没有第三方统计 SDK。

**收集的数据**：下面每一项都填"与用户关联"（Linked to the user）、"不用于跟踪"，用途只勾"App 功能"（App Functionality）。

| App Store 里的类别 | 具体是什么 | 什么时候收集 | 保存多久 |
|---|---|---|---|
| 用户内容 → 其他用户内容 | 书名、每页文字、音效方案（登录后的书库）；"这个不对"的反馈；开启读后改进时上传的朗读转写和书页文字 | 登录、或开启读后改进 | 书库：直到删除这本书或账号。上传的文字：改进完立即删除，还没改进的最多 7 或 30 天 |
| 用户内容 → 照片或视频 | 登录后书库里的封面小图 | 登录后加书 | 同书库 |
| 联系信息 → 姓名 | 家庭里给自己起的显示名（可能是真名） | 加入家庭 | 直到离开家庭或删除账号 |
| 标识符 → 用户 ID | 通过 Apple 登录的用户 ID 的哈希 | 登录 | 直到删除账号 |
| 标识符 → 设备 ID | App Attest 密钥的哈希（会话、免费额度、每日上限） | 第一次用到服务器 | 长期（免费额度要按设备记） |
| 购买 → 购买记录 | 订阅的交易 ID、商品、到期时间 | 订阅 | 长期 |
| 使用数据 → 其他使用数据 | 每台设备（哈希）每天用了多少 AI token | 每次 AI 调用 | 长期（只有数字） |

**不用填的**（按苹果的定义，"收集"指离开手机并保存超过处理这次请求所需的时间）：

- 声音：语音识别在系统里完成，我们不录音、不上传声音。
- 书页照片的缩小版：发去分析，分析完就丢，不保存。
- "直接读"时发去实时分析的文字：处理完不保存。
- 共享方案：只有音效选择和哈希，不是用户数据。

**第三方**：实时分析和读后改进的文字会发给 OpenAI 处理（按 OpenAI API 的条款不用于训练）。隐私政策里要写明。

## 2. 订阅

和 `StoreKit/PageChime.storekit` 保持一致（App 内测试用的就是这份）：

| | 月订阅 | 年订阅 |
|---|---|---|
| 商品 ID | `com.cliffdao.pagechime.plus.monthly` | `com.cliffdao.pagechime.plus.yearly` |
| 参考名称 | PageChime Plus Monthly | PageChime Plus Yearly |
| 价格 | $4.99 | $39.99 |
| 免费试用 | 1 周 | 1 周 |
| 家人共享 | 开启 | 开启 |

- **订阅群组**：PageChime Plus（两个商品同一级别，可以互相切换）。
- 商品 ID 必须和服务器的 `SUBSCRIPTION_PRODUCT_IDS` 一致，否则服务器不认。
- 价格和试用是暂定的（设计文档 10.3 第 4 条）。改价格只在 App Store Connect 改，不用发版。

**本地化的显示名称和描述**（App Store 描述限 55 个字符）：

| 语言 | 显示名称 | 描述 |
|---|---|---|
| 英文 | PageChime Plus | Every book analyzed, live sounds, the whole family |
| 简体中文 | PageChime Plus | 每本书都完整分析，实时音效，全家一起用 |
| 繁體中文 | PageChime Plus | 每本書都完整分析，即時音效，全家一起用 |

其他语言（日、韩、西、法、德、葡）可以先用英文，等母语审校时一起补。

**App 审核信息里的订阅截图**：订阅页（`PaywallView`），在模拟器里打开"设置 → 订阅"截图即可。

## 3. 其他必填项

| 项 | 状态 |
|---|---|
| 隐私政策网址 | `https://pagechime.cliffdao.com/privacy/`（内容在 `site/privacy/index.html`，见 `docs/website.md`）。订阅页和设置里已经链接 |
| 技术支持网址 | `https://pagechime.cliffdao.com/support/` |
| 版权 | `2026 duftee` |
| 联系邮箱 | `pagechime@cliffdao.com`（网站上用的也是它；收信转发还要配，见 `docs/website.md`） |
| 使用条款 | 订阅页现在链接到苹果的标准 EULA，可以先这样用 |
| 年龄分级 | 4+；不放进"儿童"分类（设计文档第 11 节） |
| 审核备注 | 不需要测试账号：不登录也能完整使用。可以写"通过 Apple 登录是可选的，只用于家庭共享书库" |
| 账号删除 | 已有：设置 → 账号 → 删除账号（审核规则 5.1.1(v)） |
| App Store 服务器通知 | App 信息 → App Store 服务器通知：版本选 **V2**，正式和沙盒的网址都填 `https://pagechime-api.pagechime-app.workers.dev/v1/appstore/notifications`。退款、撤销、续订、过期都靠它让服务器知道；不填的话，退款后订阅还会一直有效到原来的到期日 |
