# Peek 自建后端

这个示例在一台机器上运行，使用 **Go + SQLite + Codex CLI**。iPhone 只持有本服务签发的个人密钥。Codex 登录保留在服务端。没有外部数据库、统一登录或预设的远程服务。

[English quick start](#english)

## 启动

需要 Go 1.24 或更新版本、C 编译器（SQLite 的 Go 驱动使用 CGO）和支持图片输入的 [Codex CLI](https://developers.openai.com/codex/cli/)。示例用 Codex CLI 0.180.0 验证过。请在自己的独立系统用户下登录，避免给服务提供无关文件和凭据。

从项目根目录开始，在同一个终端执行以下命令。

```sh
cd server
codex login
go test ./...
go run . add-user demo
go run .
```

`add-user` 只显示一次访问密钥。先保存好，再启动服务。默认监听 `127.0.0.1:8787`。运行期间不要关闭终端。用 **Ctrl+C** 停止。调用 Codex 使用服务运行者的账号和额度。

### 模拟器联调

1. 在 Xcode 的 **Product → Scheme → Edit Scheme → Run → Arguments** 添加启动参数 `-PeekUseServer`。
2. 运行 App，点左下角的相册图标，填写 `http://127.0.0.1:8787` 和刚生成的密钥。地址末尾不用写 `/api`。
3. 回到取景器拍下内置样车。新卡片会存入本地数据库。移除参数即可恢复离线演示。

### 真机

让自己的 HTTPS 反向代理将请求转到 `127.0.0.1:8787`，保留路径、`Authorization`、`Accept-Language` 和 `X-Scan-ID`。允许 3 MiB 请求体，响应超时建议至少 90 秒。App 填写对外的 HTTPS 地址，例如 `https://peek.example.org`。真机上的 `localhost` 指向手机自身。

只给信任的人发放密钥，每人一个。不要把密钥、数据库、用户图片或带有身份信息的代理日志放进 Git。面向不受信任的网络时，请先在代理层配置访问限制和频率限制。示例只允许同时进行一次分析。

## 管理访问

在同一个 `server` 工作目录执行命令。用户名允许英文字母、数字、下划线和连字符，最长 48 个字符。

```sh
go run . add-user alex
go run . revoke-user alex
```

撤销密钥会阻止后续请求，保留该用户的历史记录。再次使用相同名字创建密钥会恢复对原有记录的访问，因此不要把同一个用户名转给别人。密钥以摘要形式保存，丢失后需要先撤销再重新签发。

## 接口约定

请求使用 `Authorization: Bearer <access-key>`。语言使用 `Accept-Language`，支持 `zh-Hans`、`zh-Hant` 和 `en`。所属用户由密钥确定。

| 请求 | 输入或响应 |
| --- | --- |
| `GET /api/session` | 验证密钥，成功返回 `{"ok":true}` |
| `POST /api/scan` | 直接提交 JPEG，`Content-Type: image/jpeg`，`X-Scan-ID` 是每次拍摄生成的 UUID。成功返回 `{"car":{...}}`。没有机动车时返回 `{"car":null}` |
| `GET /api/history` | `items` 每页最多 20 条。每条包含 `id`、毫秒时间戳 `scannedAt`、`car` 和 Base64 JPEG `thumbnail`。若有 `next`，下一页请求 `?before=<next>` |
| `GET /api/history/{id}/photo` | 获取该用户的 JPEG 预览图。不存在或属于其他用户都返回 404 |

单张 JPEG 上限 3 MiB，宽高各 64 到 2048 像素。同一次拍摄重试时沿用 `X-Scan-ID`，已入库的结果会直接返回。无效授权返回 401 或 403，服务正忙返回 429，分析失败返回 502，分析超时返回 504。

## 照片与模型

[api.go](api.go) 校验并重新编码图片。[codex.go](codex.go) 在临时目录调用 [Codex 非交互模式](https://developers.openai.com/codex/noninteractive)，使用固定提示词、只读沙箱和结构化输出。进程结束后清理工作目录。图片仍会交给 Codex 处理。服务器的 `data/peek.sqlite` 保存访问密钥摘要、三语车卡、时间、缩略图和压缩预览图。请保护好该目录。

想更换模型时，替换 `analyze` 函数即可。返回结构和验证逻辑在 [card.go](card.go)。客户端使用的是按语言展开的车卡，例如 [英文样车](../Peek/en.lproj/OceanDrive.json)。

常规测试不会调用 Codex。下面的可选测试会把仓库内的样车照片提交给当前账号的 Codex，测试记录写入临时数据库。

```sh
PEEK_LIVE_TEST=1 go test -run TestCodexDemo -count=1 -v
```

## English

Install Go 1.24+, a C compiler and the [Codex CLI](https://developers.openai.com/codex/cli/). Use a dedicated OS account. From this directory, run `codex login`, `go test ./...`, then `go run . add-user demo`. Copy the one-time key. Start the service with `go run .` in the same directory. It listens on `127.0.0.1:8787` and keeps its SQLite database under `data/`.

For a simulator on the same Mac, add `-PeekUseServer` to the scheme’s launch arguments. In the app, open the gallery icon, enter `http://127.0.0.1:8787` and paste your access key. For a phone, put an HTTPS reverse proxy in front of the local service. Enter the HTTPS base URL without `/api`. Allow 3 MiB uploads and a 90-second timeout.

Give each trusted user their own key. `go run . revoke-user demo` disables access without erasing history. Reissuing the same name restores access to those records. Keep all keys and data private. Each live scan sends a JPEG to Codex using the server operator’s account.
