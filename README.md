# DeskMate
桌伴 · macOS 本地 3D 桌宠与待办提醒

在 Apple 芯片 Mac 上使用 Xcode 运行 `Tools/build.sh`，生成的应用位于 `Build/桌伴.app`。首次从源码构建会下载 v2.0.0 发布包，核对 SHA-256 后复用内置角色和动作。已有安装包时可设置 `DESKMATE_ASSET_ZIP` 指定本地 ZIP，离线构建。
