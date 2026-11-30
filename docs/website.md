# 网站：pagechime.cliffdao.com

隐私政策和帮助页面，给 App Store Connect 和 App 里的链接用。

| 页面 | 网址 | 文件 |
|---|---|---|
| 首页 | https://pagechime.cliffdao.com/ | `site/index.html` |
| 隐私政策 | https://pagechime.cliffdao.com/privacy/ | `site/privacy/index.html` |
| 帮助 | https://pagechime.cliffdao.com/support/ | `site/support/index.html` |

在域名接好之前，同样的内容在 https://pagechime-site.pages.dev 。

## 部署

放在 Cloudflare Pages 上，项目叫 `pagechime-site`，和后端在同一个 Cloudflare 账号里，跟 Cinnabar 的服务器无关。改了 `site/` 之后，在仓库根目录运行：

```bash
backend/node_modules/.bin/wrangler pages deploy site --project-name pagechime-site --branch main
```

注意：

- 不要在 `backend/` 里运行 Pages 命令。wrangler 会读到后端的 `wrangler.toml`。2026-11-30 建项目时就因为这个，把后端代码误部署成了一个叫 `pagechime-site` 的 Worker，几十秒后删掉了，生产数据没受影响。
- 项目是"经典版" Pages（创建时用了 `--force`）。新版会变成 Worker，而 Worker 只能用 DNS 托管在 Cloudflare 上的域名；`cliffdao.com` 的 DNS 在 AWS Route 53。经典版 Pages 允许外部 DNS 用 CNAME 接入子域名。

## 接上域名（要你操作）

1. **Cloudflare**：控制台 → Workers & Pages → `pagechime-site` → Custom domains → Set up a custom domain，填 `pagechime.cliffdao.com`，选 CNAME 方式。
2. **AWS Route 53**：托管区域 `cliffdao.com` → 创建记录：
   - 记录名：`pagechime`
   - 类型：CNAME
   - 值：`pagechime-site.pages.dev`
   - TTL：300
3. 等 Cloudflare 里的状态变成 Active（通常几分钟），它会自动签发 HTTPS 证书。

## 联系邮箱

页面上现在写的是 `privacy@pagechime.cliffdao.com`（隐私）和 `support@pagechime.cliffdao.com`（帮助）。

**问题**：DNS 规定一个名字有了 CNAME 就不能再有其他记录，所以 `pagechime.cliffdao.com` 用 CNAME 接网站后，就不能再加收邮件用的 MX 记录，这两个地址收不到信。可以：

- **改用主域名的地址**，比如 `pagechime@cliffdao.com`（推荐，一个地址管隐私和帮助），MX 加在 `cliffdao.com` 上，和网站不冲突；
- 或者网站换个名字（比如 `www.pagechime.cliffdao.com`），把 `pagechime.cliffdao.com` 留给邮件。网址会变长，不推荐。

**收信转发**到你的邮箱需要一个转发服务（比如 ImprovMX 或 Forward Email，免费版就够），由你注册，然后在 Route 53 加它给的 MX 和 SPF（TXT）记录。Cinnabar 的 `privacy@cinnabar.cliffdao.com` 现在也没有 MX 记录，很可能收不到信，可以一起配。

地址定下来后，替换 `site/` 里的邮箱，重新部署即可。
