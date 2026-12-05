# PairScope

PairScope 是适用于 **macOS 和 Windows** 的美股配对与情绪桌面看板，由 **louiestone** 制作。点击 ETF 可切换相对 QQQ 的走势，配合 RSI、AAII、CNN 恐贪和 NAAIM 仓位一起查看。两个版本均可缩放、置顶和切换日夜外观。

## 下载

| 平台 | 下载 | 首次使用 |
| --- | --- | --- |
| macOS 14+ · 稳定版 | [下载 DMG（Apple 芯片和 Intel）](https://github.com/louiestone/PairScope/releases/download/v2.0.0/PairScope-2.0.0.dmg) | 打开 DMG，将 PairScope 拖进 Applications。 |
| Windows 10/11 x64 · 预览版 | [下载 Windows ZIP](https://github.com/louiestone/PairScope/releases/download/v2.0.0/PairScope-Windows-x64.zip) | 完整解压，双击 PairScope.exe。已包含 .NET，需要 Edge WebView2 Runtime。 |

[两个平台的发布说明与 SHA-256 校验文件](https://github.com/louiestone/PairScope/releases/latest) · [Windows 使用说明](Windows/使用说明.txt)

![PairScope 看板读法，左侧为 macOS 实际截图，右侧解释配对动量、RSI 和三个情绪指标](docs/dashboard-guide-zh.png)

## Mac 安装与外观

打开 DMG，将 PairScope 拖到 Applications，再双击启动。首次启动会获取行情并建立本地缓存。无需账户、API 密钥、辅助功能、录屏或管理员权限。应用只向数据提供方发起出站网络请求。

点齿轮，在「外观」中选择跟随系统、日间或夜间。这里也可以启用「登录 Mac 时打开」。如果 macOS 要求确认登录项，点应用内的系统设置按钮即可。隐藏看板后，从应用程序重新打开即可找回。

当前公开版本使用本地签名，未经 Apple 公证。如果 macOS 拦截下载的应用，请先核对发布页和 SHA-256。若你信任这个版本，可在首次尝试打开后前往「系统设置 → 隐私与安全性」，为 PairScope 选择「仍要打开」。也可以从源码构建，无需关闭系统安全保护。

## 看板内容

- 默认比较 VTV、CGDV、SCHD、XLP 相对 QQQ 的 ROC(35)。点击标的切换曲线，悬停查看历史值。两个平台都能调整 ROC 周期。macOS 还可修改配对标的。
- QQQ 日线 RSI(6) 使用 Wilder 平滑。收盘达到 75 或跌至 22 时标记确认。
- AAII 显示看多减看空的百分点差。CNN 显示恐贪指数和源时间。NAAIM 显示受访经理平均美股敞口及前期变动。红色表示看板定义的偏多方向，绿色表示偏弱方向。

## 数据怎样更新

在电脑清醒、联网且应用运行时，两个版本都会自动检查，也可手动刷新。应用退出后停止检查。macOS 可单独暂停行情刷新，三个情绪指标仍会更新。

| 数据 | 自动检查与来源 |
| --- | --- |
| AAII | 一般每小时检查。进入预计发布窗口后仍未取得本期、缺数据或请求失败时，每 15 分钟重试。两个平台都核查官网、eOption 和 Quantral 的带日期调查表，macOS 另查官方 RSS。 |
| NAAIM | 检查频率同 AAII。两个平台都可读取 eOption 文字报道和官方延迟表。macOS 另用 Vision 核验 Daily Chartbook 和 ISABELNET 公开原图中的日期及数据。Windows 预览版不含原图识别。只有报道日期时保留标注并重查。官方免费表延迟约三个月。 |
| CNN | 美股常规交易时段每分钟、休市每 15 分钟请求 CNN 的指数数据。直连失败或日期落后时比较 [CNN 每日历史备份](https://github.com/whit3rabbit/fear-greed-data)，备份仅显示观察日期，同日优先使用 CNN 直连值。 |
| 配对行情与 RSI | 从 Yahoo Finance 获取日线。Windows 盘中约每分钟检查。macOS 可选盘中检查间隔或设为手动。两个平台休市时通常每 15 分钟检查。零轴穿越和 RSI 阈值按收盘确认。 |

周度调查通常在美东周四发布，具体时间受节假日和来源转载速度影响。看板区分调查截止日、报道日、检查时间，并保留最近一次有效结果。定时检查不能保证上游立即发布或持续可用。各数据提供方保留数据权利。安装包不附带用户缓存、账户或第三方文章。图解只展示历史界面。

## 构建与维护

在 macOS 上安装 Xcode Command Line Tools，使用含 macOS 14 或更高 SDK 的工具链运行：

```sh
./scripts/package.sh
```

脚本构建通用二进制、执行离线检查、生成并验证 DMG。产物位于 dist/，附 SHA256SUMS。在 GitHub Actions 中同一脚本用于 push 和 pull request 检查。

发布者若持有自己的 Developer ID Application 证书和已保存的 notarytool 钥匙串配置，可设置 DEVELOPER_ID_APPLICATION 和 NOTARY_PROFILE 后运行打包脚本，以生成公证的 DMG。

可用以下命令诊断本机的数据源。它会写入指定路径，不会改动桌面看板的缓存：

```sh
build/PairScope.app/Contents/MacOS/PairScope --fetch-check /tmp/pairscope-feeds.json
```

macOS 源码位于 [Sources](Sources)，Windows 源码位于 [Windows](Windows)。Windows 的 [构建流程](.github/workflows/windows.yml) 会生成 x64 ZIP，启动打包后的程序并测试交互。维护新版本时，从包含两端源码的同一提交打标签，把 DMG、ZIP 和各自的校验文件放到同一个 GitHub Release。

源码采用 [MIT 许可证](LICENSE)。许可证适用于本项目代码。
