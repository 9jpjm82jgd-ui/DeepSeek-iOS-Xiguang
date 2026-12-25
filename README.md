# 汐光回信 Xiguang — DeepSeek iOS Client

## 更新公告

### 2026-12-25 · 汐光回信 1.2.0 · 自适应搜索

在 DeepSeek 聊天输入框点按搜索菜单，即可切换三种模式。原来开启智能搜索的用户默认使用自动模式，关闭的用户保持禁止搜索。

- **自动搜索**　模型可按需联网。遇到“联网查一下”“你确定？”等部分明确指令或追问，客户端会先检索再回答。
- **强制搜索**　每轮先检索。未取得有效结果时会提示重试，避免把未经核实的回答当成搜索结论。
- **禁止搜索**　同时关闭网页搜索和链接读取。仍可参考本机已有的对话资料。

连续追问时，客户端会附上近期独立检索的摘要、来源与检索时间。模型自行联网时，客户端只保留可用的来源线索，不能保证恢复网页原文。

**隐私与费用**　部分短追问会带上前一条问题的前 100 个字符作为搜索词。搜索可能另行计费，模型费用估算不含独立搜索费用。

**安装**　请下载 `DeepSeekAPI-unsigned.ipa` 并自行签名。本次未使用真实 API Key 做联网或真机验证。

独立开发的 SwiftUI 原生 DeepSeek API iPhone 客户端，提供聊天、深度推理、智能搜索和历史会话。最低 iOS 17，默认使用 DeepSeek V4.1 Flash（`deepseek-flash`）。
A native SwiftUI DeepSeek API client for iPhone with AI chat, reasoning, search, attachments, voice, and token cost tracking.

顶部按钮在 iOS 26 及以上使用系统液态玻璃，在 iOS 17 和 18 使用兼容样式。

## 汐光回信 Pro（私有开发版）

汐光回信还有一个独立维护的 Pro 私有开发版，面向复杂推理、编程与自动化任务。公开版继续专注于日常聊天。

| 功能 | 汐光回信（公开版） | 汐光回信 Pro |
| --- | --- | --- |
| 聊天、联网搜索、附件与语音 | 支持 | 支持 |
| Low / High / Max | 支持 | 支持 |
| Ultra 自适应多智能体推理（4–32 个子代理） | — | 支持 |
| Ultra Pro（不设固定子代理总数上限） | — | 支持 |
| 工作模式与 Harness 插件 | — | 支持 |
| 自定义上下文压缩阈值与输出 Token 上限 | — | 支持 |
| 每轮 Token 与 API 费用估算 | 支持 | 支持 |
| 源码 | 公开 | 私有 |

**申请体验 / 了解 Pro：** 联系开发者 [@XIAxmm（X）](https://x.com/XIAxmm)。

Pro 目前处于私有开发和测试阶段，体验资格与发布时间以开发者通知为准。暂未开放正式购买渠道。两个版本均需自行配置 DeepSeek API Key，API 用量由 DeepSeek 账户独立计费。

## Windows 上用 GitHub 编译 IPA

1. 在 GitHub 创建一个空仓库，可选私有仓库。创建时先不要添加 README。
2. 解压源码，在同时含有 `DeepSeekAPI.xcodeproj`、`App`、`.github` 的目录打开 PowerShell。把下面地址替换成你的仓库地址后执行。

   ```powershell
   git init
   git add .
   git commit -m "Add DeepSeek API iOS app"
   git branch -M main
   git remote add origin https://github.com/你的用户名/你的仓库名.git
   git push -u origin main
   ```

3. 打开仓库的 **Actions**，进入 **Build unsigned iOS IPA**，等待本次运行成功。在底部 **Artifacts** 下载 **DeepSeekAPI-unsigned**。
4. 解压 GitHub 下载的外层 ZIP，得到 **`DeepSeekAPI-unsigned.ipa`**。这是 arm64 iPhone 真机包，可交给你自己的工具签名。构建过程无需上传证书、描述文件或 API Key。

首次推送 `main` 会自动运行。也可以在该工作流页面点 **Run workflow** 手动执行。Artifacts 保留 14 天。

有 Mac 时，可以用 Xcode 26 或更新版本打开 `DeepSeekAPI.xcodeproj`。本地编译未签名包的命令是 `bash scripts/build-unsigned-ipa.sh`，生成路径为 `dist/DeepSeekAPI-unsigned.ipa`。

## 使用

- 安装后点左上角菜单，再点左下角「未配置 API Key」，填入自己的 [DeepSeek API Key](https://platform.deepseek.com/api_keys) 并点保存。仅使用官方 `https://api.deepseek.com`，密钥保存于 iPhone 钥匙串。
- 聊天支持流式输出、展开思考过程、联网搜索及来源链接、读取消息里的网页链接、复制代码、停止生成和重试最新回答。回复支持 Markdown 标题、引用、分隔线、嵌套列表、任务列表、表格和常用 LaTeX 公式。
- 公开版仅包含聊天功能，不提供工作模式、电脑执行插件或模式切换入口。深度思考仅提供 Low、High、Max；关闭开关可使用非思考模式。
- 每条已生成回复可展开 Token 与 API 费用明细，显示实际返回的输入、输出、缓存命中及人民币模型费用估算。缺失用量不按零费用计算；以 DeepSeek API 账单为准。
- 输入框的「＋」可选照片、拍照和选择文件。支持普通图片、PDF、Word、PPT、Excel 及文本和代码等 API 支持的文件。单个附件在 App 内限制为 32 MiB，每条消息最多 10 个附件。设置中的「保留文档图表」用于需要解析的 PDF、Word、PPT 等文档。
- 点按语音按钮开始录音，再点一次转写。也可以按住语音按钮录音后松开转写。转写结果进输入框，核对后再发送。可用消息下的扬声器朗读，或用右上角扬声器切换自动朗读。每次朗读限正文前 8,000 个字符。
- 侧栏可按标题或正文搜索，长按记录可重命名或删除。对话存于本机，与官方 App 的账户和对话列表独立。附件会上传至 DeepSeek API 的文件列表，若需删除服务端附件可使用 [Files API](https://api-docs.deepseek.com/guides/files_api/)。
- 这是通过 API Key 使用的独立客户端。语音是录音转写加朗读，官方 App 的实时语音通话与云端账号同步未实现。接口调用按 DeepSeek API 账户计费。

## 接口文档

- [联网搜索与链接读取](https://api-docs.deepseek.com/guides/web_tools/)
- [文件解析](https://api-docs.deepseek.com/guides/document_parsing/)
- [语音转文字](https://api-docs.deepseek.com/guides/asr/)
- [文字转语音](https://api-docs.deepseek.com/guides/tts/)
