# KeyboardTools（键盘工具栏）

键盘弹出时，在键盘底部中央（地球和麦克风图标之间）显示一排小按钮：
**全选 / 复制 / 粘贴 / 换行**。

- 目标设备：iPhone 14 Pro（iOS 16.7.2），Dopamine roothide
- 架构：arm64 + arm64e（deb 声明为 `iphoneos-arm64e`）
- 设置入口：系统设置 → 键盘工具栏
- 可调项：总开关、各按钮显示/隐藏、按钮高度（24–48）、文字大小（12–20）、底部边距（16–48）、触感反馈

## 实现方式

- 不占用 `inputAccessoryView`，避免覆盖 Notes 等应用自带的键盘工具条
- 监听系统键盘弹出/收起/尺寸变化通知，键盘确认弹出后用独立小浮窗把工具条显示在键盘底部中央（浮窗层级高于键盘，且不会抢走键盘焦点）
- 跳过 SpringBoard 进程并延迟到键盘弹出后才创建/显示界面，避免启动时把 SpringBoard 带崩进安全模式
- 按钮动作通过当前第一响应文本控件执行：`selectAll:` / `copy:` / `paste:`；换行对 `UITextField` 触发 `textFieldShouldReturn:`，对 `UITextView` 调用 `insertText:@"\n"`
- 设置通过共享偏好域 `com.ajun.keyboardtools` 读写，修改后通过 Darwin 通知即时刷新
- 1.3.0：修正浮窗层级为 `10^9` 确保高于键盘；按钮动作改走 `UIApplication sendAction:` 响应者链；监听 `becomeFirstResponder` 跟踪当前输入框并在部分 App 通知异常时兜底刷新；设置页新增“显示调试信息”开关
- 1.3.1：过滤配置由 `Classes = UIApplication` 改为 RootHide 推荐的 `Bundles = springboard / UIKit / TextInput`；修复除“设置”外其它 App 不注入插件、呼出键盘没有工具栏的问题

## 构建（RootHide Theos）

```bash
export THEOS=~/theos-roothide
cd tweaks/KeyboardTools
gmake package FINALPACKAGE=1
# 产物：packages/com.ajun.keyboardtools_1.3.1_iphoneos-arm64e.deb
```

把产物复制到仓库根目录的 `debs/`，然后运行 `python3 build_repo.py` 更新索引。
