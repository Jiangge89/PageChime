# PageChime 隐私政策（草稿）

> 草稿，2026-11-30。按代码实际做的事写成，上线前请人审阅。要填的：`[联系邮箱]`、`[生效日期]`、运营者名称。发布后把网址填进 App Store Connect，并在订阅页加链接（`PaywallView` 的 `.subscriptionStorePolicyDestination(url:for: .privacyPolicy)`）。英文版在后面。

## 中文

PageChime 在你给孩子读书时播放合适的音效。我们只收集做到这件事所需要的数据，不做广告，不卖数据，也不跟踪你在其他 App 和网站上的活动。

### 留在你手机上的

- **你的声音**：语音识别由 iOS 完成，我们不录音，也不上传声音。
- **朗读记录**：听到的文字、响了哪些音效、你标的"不对"，最多保存 30 天，可以在"设置"里随时删除。
- **书页照片**：在手机上识别文字，照片本身不保存。

### 发到我们服务器的

| 数据 | 用途 | 保存多久 |
|---|---|---|
| 书页的缩小图和读书时的文字 | 实时分析该放什么音效 | 不保存，分析完即丢 |
| 开启"读后改进"时：朗读记录和书页文字 | 改进这本书的音效方案 | 改进完立即删除；还没改进的最多保存 7 天或 30 天（你选） |
| 登录后：书库（书名、ISBN、每页文字、音效方案、封面小图、你的反馈） | 换手机不丢，家人共用 | 直到你删除这本书或账号 |
| 家庭里你的显示名 | 让家人认出你 | 直到你离开家庭或删除账号 |
| Apple 登录的用户 ID（只存哈希） | 识别你的账号 | 直到你删除账号 |
| 设备标识（App Attest 密钥的哈希）、每天用了多少 AI | 免费额度、防止滥用 | 长期，只有数字 |
| 订阅的交易信息 | 在全家的手机上开通订阅 | 长期 |

**共享方案**：有条码的书，我们会把音效选择和触发词的哈希（不可还原成文字）合并成这本书的共享方案，供所有用户使用。共享方案里没有书的文字，也没有你的任何个人信息。读后改进时你可以选择不分享。

### 第三方

- **OpenAI**：实时分析和读后改进的文字会发给 OpenAI 处理。按 OpenAI API 的条款，这些数据不会被用来训练模型。
- **Cloudflare**：我们的服务器和数据库运行在 Cloudflare 上。
- **Apple**：登录、App Attest 和订阅由 Apple 处理。

### 儿童

PageChime 是给家长用的。读书时孩子的声音可能被识别成文字，所以我们默认不上传朗读记录，保存期限尽量短，你也可以随时删除。

### 你的权利

- 在"设置"里删除所有朗读记录，或删除已上传、还没改进的文字。
- 在"设置 → 账号"里删除账号：书库、家庭显示名和这台手机还在等待改进的文字会一起删除，并撤销 Apple 登录的授权。
- 如果你在欧盟、英国或其他有相关法律的地区，可以联系我们查询、导出或删除你的数据：`[联系邮箱]`。

### 变更

隐私政策有实质变化时，我们会在 App 里告诉你。

生效日期：`[生效日期]`

---

## English

PageChime plays sound effects that match the story while you read aloud to your child. We collect only what that needs. We don't show ads, sell data, or track you across other apps and websites.

### What stays on your phone

- **Your voice.** Speech recognition is done by iOS. We don't record or upload audio.
- **Reading records.** The words heard, which sounds played and what you marked wrong, kept for up to 30 days. You can delete them in Settings at any time.
- **Page photos.** The text is read on your phone, and the photos aren't kept.

### What reaches our server

| Data | Why | How long |
|---|---|---|
| A small copy of each page and the words heard while reading | To choose sounds in real time | Not kept; discarded once analyzed |
| With "Improve books after reading" on: reading records and the book's text | To improve that book's sounds | Deleted as soon as the book is improved; otherwise after 7 or 30 days, as you choose |
| When signed in: your bookshelf (titles, ISBNs, page text, sound plans, small cover pictures, your feedback) | So your books follow you and your family | Until you delete the book or the account |
| Your display name in a family | So your family knows who you are | Until you leave the family or delete the account |
| Your Sign in with Apple user ID (stored only as a hash) | To recognize your account | Until you delete the account |
| A device identifier (hash of an App Attest key) and daily AI usage counts | Free limits and preventing abuse | Kept; numbers only |
| Subscription transaction details | To unlock your subscription on your family's phones | Kept |

**Shared plans.** For books with a barcode, sound choices and hashed trigger phrases, which can't be turned back into text, are combined into a shared plan that everyone can use. Shared plans contain no book text and nothing about you. You can choose not to share improvements.

### Third parties

- **OpenAI** processes the text for live analysis and improvements. Under OpenAI's API terms, it isn't used to train models.
- **Cloudflare** hosts our server and databases.
- **Apple** handles sign-in, App Attest and subscriptions.

### Children

PageChime is meant for parents. A child's words may be heard while reading, so reading records aren't uploaded unless you turn that on. They're kept as briefly as possible, and you can delete them at any time.

### Your choices

- In Settings, you can delete all reading records, or delete readings you've uploaded that haven't been used yet.
- In Settings → Account, you can delete your account. This deletes your bookshelf, your family display name and this phone's readings still waiting for improvement, and revokes Sign in with Apple.
- In the EU, the UK or anywhere with similar laws, you can contact us to access, export or delete your data: `[contact email]`.

### Changes

We'll tell you in the app if this policy changes in a meaningful way.

Effective: `[date]`
