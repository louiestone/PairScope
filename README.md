# PairScope

macOS 桌面上的美股配对与情绪看板，由 **louiestone** 制作。可拖动、缩放、置顶，也可以留在桌面层。使用系统原生窗口和图表。支持 macOS 14 及以上版本，安装包同时包含 Apple 芯片和 Intel 版本。

[下载最新的 Mac 安装包](https://github.com/louiestone/PairScope/releases/latest)

## Windows 桌面预览版

Windows 10/11 x64 可用。[Windows 下载页](https://github.com/louiestone/PairScope/releases/tag/windows-v2.0.0-preview.1) · [使用说明](Windows/使用说明.txt)。完整解压后双击 PairScope.exe。无需安装 .NET，需要 Microsoft Edge WebView2 Runtime。支持两张交互图表、三个自动更新的情绪指标、日夜主题和置顶。此版使用带日期的 NAAIM 文字来源，暂未移植原图 OCR。

## Mac 安装与外观

打开 DMG，将 PairScope 拖到 Applications，再双击启动。首次启动会获取行情并建立本地缓存。无需账户、API 密钥、辅助功能、录屏或管理员权限。应用只向数据提供方发起出站网络请求。

点齿轮，在「外观」中选择跟随系统、日间或夜间。这里也可以启用「登录 Mac 时打开」。如果 macOS 要求确认登录项，点应用内的系统设置按钮即可。隐藏看板后，从应用程序重新打开即可找回。

当前公开版本使用本地签名，未经 Apple 公证。如果 macOS 拦截下载的应用，请先核对发布页和 SHA-256。若你信任这个版本，可在首次尝试打开后前往「系统设置 → 隐私与安全性」，为 PairScope 选择「仍要打开」。也可以从源码构建，无需关闭系统安全保护。

## 看板内容

- 默认比较 VTV、CGDV、SCHD、XLP 相对 QQQ 的 ROC(35)。点击标的切换曲线，悬停查看历史值。参数可在设置中修改。
- QQQ 日线 RSI(6) 使用 Wilder 平滑。收盘达到 75 或跌至 22 时标记确认。
- AAII 显示看多减看空的百分点差。CNN 显示恐贪指数和源时间。NAAIM 显示受访经理平均美股敞口及前期变动。红色表示看板定义的偏多方向，绿色表示偏弱方向。

## 数据怎样更新

在应用运行、Mac 清醒且联网时，即使看板隐藏或行情设为手动，三个情绪指标也会独立检查。打开或唤醒时立即检查，也可点刷新按钮。应用退出后不发出请求。

| 数据 | 自动检查与来源 |
| --- | --- |
| AAII | 一般每小时检查。进入预计发布窗口后仍未取得本期、缺数据或请求失败时，每 15 分钟重试。同时比较官网、官方 RSS 和 eOption 报道。缺少当期截止日时，还会核查 Quantral 带明确截止日和三项比例的公开表格。 |
| NAAIM | 检查频率同 AAII。比较 Daily Chartbook 免费原图、ISABELNET 图文及 eOption 报道，使用 macOS Vision 在本机识别图表并核对日期、数值与变动。只有报道日期时保留标注并重查。官方免费表延迟约三个月。 |
| CNN | 美股常规交易时段每分钟、休市每 15 分钟请求 CNN 的指数数据。直连失败或日期落后时比较 [CNN 每日历史备份](https://github.com/whit3rabbit/fear-greed-data)，备份仅显示观察日期，同日优先使用 CNN 直连值。 |
| 配对行情与 RSI | 从 Yahoo Finance 获取日线。盘中按所选间隔更新，休市一般每 15 分钟。可单独设为手动。零轴穿越和 RSI 阈值按收盘确认。 |

周度调查通常在美东周四发布，具体时间受节假日和来源转载速度影响。看板区分调查截止日、报道日、检查时间，并保留最近一次有效结果。定时检查不能保证上游立即发布或持续可用。各数据提供方保留数据权利。仓库和 DMG 不附带行情、第三方文章、账户或用户缓存。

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

源码采用 [MIT 许可证](LICENSE)。许可证适用于本项目代码。
