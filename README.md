# 汐光回信

SwiftUI 原生 iPhone 客户端，按参考截图实现首页、圆角输入框、深度思考和智能搜索开关、滑出的历史侧栏。最低 iOS 17，默认使用 DeepSeek V4.1 Flash（`deepseek-flash`）。
顶部按钮在 iOS 26 及以上使用系统液态玻璃，在 iOS 17 和 18 使用兼容样式。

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
- 输入框底部点「深度思考」右侧的小箭头可选择 Low、High、Max、Ultra X5、Ultra X10、Ultra X20 或 Ultra Smart。Ultra 按题目分工，并派一路盲复核者与首轮分析并行，盲复核者只收到原始对话和独立验证指令。中途协调根据分歧分派交叉复核，复核者只看被指定的笔记。最后根据推导、复现实例和反例综合并流式输出，智能搜索由综合请求执行。
- Ultra 的所有阶段使用 Max。X5、X10、X20 都有 1 次首轮分工、1 路盲复核、1 次中途协调和 1 次最终综合。除此之外，首轮分析与交叉复核分别为 X5 的 1 路和 0 路、X10 的 4 路和 2 路、X20 的 9 路和 7 路。完整一轮分别调用 API 5、10、20 次。
- Ultra Smart 在首次 Max 请求中同时完成分工和路数规划。至少安排 1 路首轮分析和 1 路盲复核，每轮总调用次数介于 X5 和 X20 之间。
- 输入框的「＋」可选照片、拍照和选择文件。支持普通图片、PDF、Word、PPT、Excel 及文本和代码等 API 支持的文件。单个附件在 App 内限制为 32 MiB，每条消息最多 10 个附件。设置中的「保留文档图表」用于需要解析的 PDF、Word、PPT 等文档。
- 点按语音按钮开始录音，再点一次转写。也可以按住语音按钮录音后松开转写。转写结果进输入框，核对后再发送。可用消息下的扬声器朗读，或用右上角扬声器切换自动朗读。每次朗读限正文前 8,000 个字符。
- 侧栏可按标题或正文搜索，长按记录可重命名或删除。对话存于本机，与官方 App 的账户和对话列表独立。附件会上传至 DeepSeek API 的文件列表，若需删除服务端附件可使用 [Files API](https://api-docs.deepseek.com/guides/files_api/)。
- 这是通过 API Key 使用的独立客户端。语音是录音转写加朗读，官方 App 的实时语音通话与云端账号同步未实现。接口调用按 DeepSeek API 账户计费。

## 接口文档

- [联网搜索与链接读取](https://api-docs.deepseek.com/guides/web_tools/)
- [文件解析](https://api-docs.deepseek.com/guides/document_parsing/)
- [语音转文字](https://api-docs.deepseek.com/guides/asr/)
- [文字转语音](https://api-docs.deepseek.com/guides/tts/)
