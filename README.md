# 爽窥 · Peek

拍一辆街上的车，收一张游戏车卡。把准星点到车身上，按下快门，看它从街景里浮出来。星级、马力、零百和街头身价都留在这张卡上。

**[在模拟器里试玩](#在模拟器里试玩) · [接自己的后端](server/README.md) · [English](#english)**

<p>
  <img src="docs/camera.png" width="32%" alt="在取景器中瞄准一辆橙色保时捷">
  <img src="docs/card.png" width="32%" alt="车身抬起，显示街头身价和性能卡">
  <img src="docs/history.png" width="32%" alt="从扫描记录回看同一辆车">
</p>

## 在模拟器里试玩

只需要一台能运行 Xcode 的 Mac。工程已生成，不用先装 Go、登录 Codex 或注册开发者账号。

1. 下载并解压源码，用 Xcode 打开 [Peek.xcodeproj](Peek.xcodeproj)。
2. 选择 **Peek** 和一台 iOS 18 或更新版本的 iPhone 模拟器，按 **⌘R**。
3. 拍下内置样车。点「返回 ○」或下滑回到取景器，再点左下角的相册图标打开记录。点一张车卡即可全屏查看，左右滑动换车。轻点画面显隐日期、时间和关闭按钮，下滑返回。

模拟器默认用内置照片和预设车卡，车身分割和扫描光实时运行。重启后清空演示记录。切换 App 语言即可体验简体中文、繁體中文或 English。

## 自己拍车

1. 按[后端说明](server/README.md)运行自己的 Go 服务，生成个人访问密钥。真机需要能访问这个服务的 HTTPS 地址。
2. 在 Xcode 的 **Peek → Signing & Capabilities** 中选择自己的 Team，把示例 Bundle Identifier 换成自己的唯一标识，再运行到 iPhone。
3. 点取景器左下角的相册图标，输入服务地址和它签发的密钥。也可以先拍一辆车，连接完成后会继续这次扫描。

项目没有公共分析地址、开发者签名或共享密钥。每台服务器管理自己的数据和 Codex 用量。只连接你信任的服务。

## 扫描时发生了什么

- **取景** · Apple Vision 在本机识别画面，每秒最多一次。汽车、巴士和货车显示小车图标，摩托车和踏板车有独立图标。没有图标也可以拍。
- **抠图** · 点按对焦选择目标。Vision 分割车身，Core ML 的 DeepLabV3 可在前景分割失败时接手。收边、羽化、扫描光和抬升在设备上完成。
- **分析** · 只支持直接拍摄。按快门后，App 优先裁出车身及附近画面，未分割成功时使用取景画面。重新编码的 JPEG 会交给你配置的服务器和 Codex。
- **星级** · Codex 识别车型版本和可见改装，服务器按固定规则计星。普通私家车 2 星起，雅阁等中高级家轿 3 星，Type R 等性能版 4 星。成套改装加 1 星，深度改造加 2 星，最多升到 4 星。5、6 星留给稀有车型。
- **回看** · 服务器按用户保存三语车卡和压缩图片。切换语言重看不需要再次分析，数值和星级保持一致。

这是一个娱乐项目。车型和年款可能识别有误，游戏属性由模型补全，不能用于鉴定或估价。

## 开发

| 目录 | 内容 |
| --- | --- |
| [Peek/Camera](Peek/Camera) | 相机、缩放、对焦和取景提示 |
| [Peek/Scan](Peek/Scan) | 车身蒙版、羽化与动画 |
| [Peek/Design](Peek/Design) | 取景界面、车卡和金额数字 |
| [Peek/Network](Peek/Network) | 连接自建服务、钥匙串和网络请求 |
| [server](server) | 独立的 Go、SQLite 和 Codex CLI 示例 |

在 Xcode 中按 **⌘U** 运行客户端测试。工程由 [project.yml](project.yml) 生成，增删文件后可用 [XcodeGen](https://github.com/yonaskolb/XcodeGen) 执行 `xcodegen generate`。重新生成会覆盖直接在工程中修改的签名设置，分享前请保留示例配置。

## English

Peek is a small SwiftUI vehicle scanner for iPhone. Aim at a car or motorbike, tap the shutter and get a game-style card. The make, model and stats are for fun.

**Offline demo** — Open [Peek.xcodeproj](Peek.xcodeproj) in Xcode, choose an iPhone simulator running iOS 18 or later and press **⌘R**. Tap the shutter, return to the camera, then tap the gallery icon at the bottom left. Open a card to view it full screen. Swipe between cars, tap to toggle the date and close button, or swipe down to return. The sample image and card ship with the project. No account is needed.

**On a real iPhone** — Choose your own signing team and unique bundle identifier. Run the [self-hosted backend](server/README.md#english) with your own Codex login. Open the gallery icon to enter the HTTPS server URL and the access key issued by that server. Live scanning sends a JPEG to the selected server and Codex. History lives on that server. No hosted service is provided.

## 素材与说明

- [样车与截图来源](docs/README.md) · [图标绘制代码](Artwork/Icon.swift)
- [Barlow Condensed](https://github.com/jpt/barlow) · [SIL Open Font License](Peek/Design/Fonts/OFL.txt)
- [DeepLabV3](https://developer.apple.com/machine-learning/models/) · [随模型附带的许可证](Peek/Scan/DeepLab-LICENSE.txt)

独立制作的非官方项目。未包含游戏截图、音乐或从游戏中提取的界面素材。
