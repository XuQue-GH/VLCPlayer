# VLC 播放器（试玩版）

独立于 PrivateAlbum 的 iOS 视频播放器原型，播放内核使用 **MobileVLCKit 3.7.5**，不嵌入私密相册工程。

## 这一版能做什么

- 从「文件」导入视频（可多选），支持 MKV / AVI / HEVC / MP4 等 VLC 能解的格式
- 内置 10 秒测试片段，安装后不用导入也能先试播
- 锁屏：锁定后隐藏控件并禁用画面手势，只保留解锁按钮
- 单击画面显示/隐藏控件，双击左/右半屏 ±10 秒
- 左右拖动进度、上下拖动调亮度/音量（左侧亮度、右侧音量）
- 倍速循环 0.5× / 0.75× / 1× / 1.25× / 1.5× / 2×，并记忆上次倍速
- 适应/填充画面、静音、单曲/列表循环、播放列表
- 播放结束重播；多视频时自动下一个
- 支持从 Files「共享/用其他 App 打开」直接把视频丢进来
- 竖屏、横屏都可以播放；播放时隐藏状态栏与底部 Home 指示条

## 构建

GitHub Actions 两个通道（Intel / ARM）都会产出 IPA：

1. `xcodegen generate`
2. `pod install`
3. `xcodebuild -workspace VLCPlayer.xcworkspace -scheme VLCPlayer ...`

产物为未签名 IPA，适合 TrollStore 直接安装。

## 说明

- 这版是试玩原型，先验证 VLC 内核、手势与控件手感；还没有做字幕外挂、投屏、后台播放控制。
- 播放内核：VideoLAN MobileVLCKit，LGPLv2.1；VLC 为 VideoLAN 的商标，本项目仅个人测试使用。
