# 墨页的更新组件

墨页 1.3.1 起使用 [Sparkle 2.11.1](https://github.com/sparkle-project/Sparkle/releases/tag/2.11.1) 提供更新。日常构建与运行测试均不需要更新签名密钥。

## 来源和离线构建

- 官方发行文件为 `Sparkle-2.11.1.tar.xz`，SHA-256 为 `d1ab0b72bb04127d1bc3c530a65521a69399149c772d18937e4b5a18a73ade98`。
- 本目录的 `Sparkle-2.11.1.framework.tar.xz` 只包含从该发行文件提取的完整 `Sparkle.framework`。构建时先核验此压缩包的 SHA-256，再验证框架内嵌的代码签名。框架内的辅助程序和符号链接保持原样。
- 维护者可以从官方文件解压到临时目录，执行 `COPYFILE_DISABLE=1 tar -cJf Sparkle-2.11.1.framework.tar.xz -C 解压目录 Sparkle.framework` 重新打包。归档元数据可能不同，替换前要比对展开内容、验证签名并同步更新 `build.sh` 中的校验值。
- [原始许可](Sparkle-LICENSE.txt) 同时收录在「帮助」菜单的第三方许可中。

## 验证更新路径

`./build.sh release` 构建 arm64 与 x86_64 通用压缩包及校验文件。`./Tools/appcast.sh --test` 以这个 ZIP 为输入，验证签名和版本，在一次性副本上运行隔离测试。首次运行会从官方发行页下载签名工具，校验后缓存在 `.build/sparkle-tools-2.11.1/`。可先用 `./Tools/appcast.sh --prepare` 准备好工具，然后离线测试。

测试程序使用单独的应用标识、临时签名和仅监听 127.0.0.1 的服务。它生成测试清单，验证清单和 ZIP 的签名，再由低一个构建号的测试客户端通过 Sparkle 读取清单，断言识别到预期版本及下载地址。测试不读正式签名私钥，不安装应用，不生成正式发布物。临时身份仅用于本次测试，无法用于给墨页用户推送更新。

## Developer ID 签名与 Apple 公证

普通构建使用临时签名。准备公开发行时，需在钥匙串中安装带私钥的 Developer ID Application 身份，并使用 `xcrun notarytool store-credentials` 保存公证配置。不要把密码、私钥、证书文件或 App 专用密码写入代码仓库。

1. 将环境变量 `MOYE_SIGN_IDENTITY` 设置为钥匙串中的完整身份名称，`MOYE_NOTARY_PROFILE` 设置为已有配置名。`./Tools/notarize.sh --check` 只检查本机工具、身份和配置名。
2. 确认提交到 Apple 后运行 `./Tools/notarize.sh --submit`。构建按 [Sparkle 的辅助程序签名顺序](https://sparkle-project.org/documentation/sandboxing/) 从内向外签名，启用 Hardened Runtime 和可信时间戳。脚本等待 Apple 接受后在应用上附加票据，验证后重新压缩并计算校验值。
3. 运行 `./test.sh` 和 `./Tools/appcast.sh --test`，确认使用的是已公证的最终 ZIP，随后从下一节第 3 步生成更新清单。重新执行 `./build.sh release` 会替换已附加票据的构建。

参考 Apple 的[发行签名说明](https://developer.apple.com/documentation/xcode/creating-distribution-signed-code-for-the-mac)和[公证工作流](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)。

## 维护者生成正式清单

1. 递增 `Resources/Info.plist` 中的 `CFBundleVersion`，同步更新 `CFBundleShortVersionString` 和 `Docs/releases/<版本号>.txt`。构建号用于比较版本。
2. 运行 `./build.sh release`、`./test.sh` 和 `./Tools/appcast.sh --test`。每次重新压缩都会使旧清单失效，构建脚本会把旧清单移至 `.build/`。
3. 使用持有墨页更新签名身份的 Mac 运行 `./Tools/appcast.sh`。脚本从系统钥匙串读取专用身份，检查它与应用内的公钥匹配，使用官方工具签名，复核版本、应用标识、下载路径、清单和归档签名后才写入 `dist/appcast.xml`。系统可能要求本机操作者授权。签名私钥不进入仓库、脚本、发行包或命令行参数。
4. 仅在决定发布后，将同一次构建的 ZIP、SHA-256 文件和 `appcast.xml` 放入同一个 `v<版本号>` 的 GitHub 正式 Release。应用从 `https://github.com/xujipm/Moye/releases/latest/download/appcast.xml` 读取最新清单。不要在签名后手工修改清单或重新压缩 ZIP。脚本本身不会上传文件。

应用的本地代码签名、Apple 公证和 Sparkle 更新签名互相独立。旧版 1.3.0 尚未接入 Sparkle，需要手动安装首个支持更新的版本。公开发行后仍应在独立环境验证真实下载和更新安装。
