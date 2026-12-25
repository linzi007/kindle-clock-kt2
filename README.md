# Kindle Clock KT2 · 厦门天气时钟

为 Kindle Basic 2014 / KT2 适配的 KUAL 时钟：大字时间、中英文日期、厦门天气（摄氏度）和电量。参考 [mattzzw/kindle-clock](https://github.com/mattzzw/kindle-clock) 的 Shell + KUAL + FBInk 方案，按实机硬件重新适配。

## 支持的设备

- Kindle Basic 2014 / KT2，型号代码 C6，固件 5.12.2.2。
- 600×800 竖屏，设备自带 Palatino 字体和中文字体（STHeiti / STSong）。
- 设备已完成越狱，并安装可用的 KUAL。越狱、hotfix、MRInstaller 和 KUAL 安装包不在本仓库中。

尚未验证其他机型或固件。这里的 PW2 FBInk 构建是经 KT2 实机验证的 ARMv7 版本，不代表时钟脚本适用于所有 PW2 设备。

## 安装

在 Mac 或 Linux 上安装 Python 3、curl 和 Git，然后运行：

```sh
git clone https://github.com/linzi007/kindle-clock-kt2.git
cd kindle-clock-kt2
sh scripts/fetch-fbink.sh
```

下载脚本从 FBInk 原作者附件取得 1.25.0 PW2 构建，校验压缩包及可执行文件的 SHA-256，只提取 `PW2/bin/fbink` 到 `clock/bin/fbink`。仓库不存放第三方二进制；不会覆盖设备的 hotfix FBInk。

将整个 `clock/` 文件夹复制到 Kindle USB 存储的 `extensions/clock/`，安全弹出后拔线。开始前在 Kindle 设置中连接 Wi-Fi，并确认日期和时间正确。首次安装后先运行 **Clock: Suspend Test**；测试通过后再用 **Clock: 中文 · 开始** 或 **Clock: Start (English)**。

## 使用

从 KUAL 选择：

- **Clock: 中文 · 开始** / **Clock: Start (English)**：持续运行，每分钟刷新。平时只局部刷新 `HH:MM` 区域（不整屏闪），每 30 分钟整屏完整刷新一次减少残影。只有 `runtime/suspend-ok` 存在且找到可写 RTC wakealarm 时才在两次刷新之间 suspend；否则走保持唤醒模式。
- **Clock: 中文 · 测试（2 分钟）** / **Clock: Test (2 min, English)**：显示约两分钟后自动重新加载 Kindle 主界面。建议先用它检查显示和天气。
- **Clock: Suspend Test (about 1 min)**：接管屏幕后做 3 轮、每轮 20 秒的 RTC 闹钟 + suspend 测试。3 轮都按预期醒来才写入 `runtime/suspend-ok`，结果写到 `runtime/suspend-test.txt` 和 `runtime/clock.log`；结束后自动恢复主界面。
- **Clock: Stop**：写入停止请求；仅在仍能进入 KUAL 时可用。持续时钟会暂停主界面，通常需要长按电源键直到设备重启退出；可能需要约 40 秒。没有开机自启。

时钟进程使用北京时间 `TZ=CST-8`，读取设备系统时钟，不自动校时。固定地点为中国厦门；城市、日期、天气和提示文案有中文 / 英文两套；没有室温传感器显示或前光控制。

### 中文界面

中文菜单项等价于给 `clock.sh` 传语言参数：`sh launch.sh start zh` / `sh launch.sh preview zh`；英文为 `en`（默认）。中文界面显示：

- 顶部：`厦门 · 中国`；日期：`2026年12月25日 星期五`；时间仍是 24 小时制 `HH:MM`
- 日期下一行：`农历丙午年冬月十七 · 圣诞节`。显示农历年月日和当日节日，节气也在这里（`大雪`、`冬至`）；数据在 `clock/lunar.txt`（2025–2040，共 5844 天，由 `scripts/gen-lunar.py` 用 lunar_python 1.5.0 生成），超出范围的日期只是不显示这一行
- 天气状况用 wttr.in 的 `lang=zh-cn` 返回（例如“小雨”“多云”）
- 温度：大号 `今日 14~19°C` 是一天的最高/最低温范围（wttr.in `format=j1` 的 `maxtempC` / `mintempC`），下面的小字 `现在 19°C` 是当前温度；取不到范围时退回只显示当前温度
- 底部：`天气更新 23:17  |  电量 92%`；预览提示：`测试：2 分钟后返回主界面` / `长按电源键重启，退出时钟`
- 中文字体用设备内置的 `/usr/java/lib/fonts/STHeitiMedium.ttf`，没有则用 `STSongMedium.ttf`；两者都找不到或预检失败时会在启动前报错退出
- 中文/英文切换后，缓存的天气状况文案要等下一次成功更新才会切到当前语言

### 屏幕刷新

分钟变化时只清空并重画时间区域（`top=180,left=24,width=552,height=270`），用 FBInk `-W DU` 局部刷新，不整屏闪；首次进入、天气更新以及每 30 分钟（分钟为 `00`/`30`）才用 `draw 1` 做整屏 `-f` 完整刷新清残影（原先每 5 分钟）。想降低全刷频率可改 `clock.sh` 主循环里的 `case "$_MM" in 00|30)`；若某台设备上 DU 波形效果不好，可把 `draw_time` 的 `-W DU` 换成 `-W A2`。

天气来自 `https://wttr.in/Xiamen?m&format=%C%7C%t`（中文界面追加 `&lang=zh-cn`）。成功后每小时更新，失败后最多每五分钟重试；连接超时 5 秒、单次请求最多 12 秒，连接 Wi-Fi 最多等待 20 秒。离线时仍显示时间；保留上次成功天气并显示更新时间，无缓存时显示 `Weather unavailable` / `天气不可用`。每次天气请求结束（成功或失败）都会执行 `wirelessEnable 0` 关掉 Wi-Fi，下一次请求再打开；退出时恢复进入前的 Wi-Fi 状态。运行期间 CPU governor 设为 `powersave`，退出时恢复原值。

## 实机验证与已知限制

时间、日期、电量及连接 Wi-Fi 后的厦门天气已在 KT2 上确认显示；普通两分钟测试有完整自动恢复主界面的日志。

旧版删掉深休眠后，时钟运行时整机一直保持 CPU 唤醒，天气请求后也不关 Wi-Fi，因此插着 USB 仍可能净掉电。本版在天气请求后关闭 Wi-Fi（退出时恢复原值）、把 CPU governor 设为 `powersave`（退出时恢复），并新增 `Clock: Suspend Test`：用 `/sys/class/rtc/rtc*/wakealarm` 加 `echo mem > /sys/power/state` 在每分钟之间 suspend。

历史上用 `rtcwake`（rtc1）做的 20 秒休眠测试等到 111 秒才返回，所以旧版删掉了休眠。新的 wakealarm 写法按社区资料避开了 powerd 的 `rtcWakeup` 覆盖路径；必须先在 KT2 上跑 **Clock: Suspend Test**，`runtime/suspend-test.txt` / `runtime/clock.log` 显示 3/3 PASS 后，**Clock: Start** 才会启用 suspend。测试失败或运行中连续 3 次 suspend 失败会退回保持唤醒模式。**2026-12-25 已在这台 KT2 实机验证：Clock: Suspend Test 3/3 PASS，3 轮分别 20s / 20s / 19s 醒来。**

持续运行时曾出现 Wi-Fi 状态持续为 `PENDING`，网络重连问题仍待调查。天气可能保留旧值，应查看其更新时间。以上改动已通过本地模拟回归，并在 KT2 上完成 suspend 测试；Clock: Start 下的长期耗电表现尚待观察。

正常退出会恢复 Kindle 主界面、原屏保属性、Wi-Fi 和 CPU governor 原值；这次界面重新加载可能出现启动画面。日志位于 `extensions/clock/runtime/clock.log`，天气错误在同目录 `weather-error.txt`。

## 诊断和本地检查

可选：把 `diagnostics/` 复制为 Kindle 的 `extensions/clock-setup/`，在 KUAL 点击 **Clock: Check Device**。它读取硬件状态并写入 USB 根目录的 `clock-device-check.txt`，不修改系统配置。

```sh
sh -n clock/clock.sh
sh -n clock/launch.sh
sh -n scripts/fetch-fbink.sh
python3 tests/verify-clock.py
```

模拟检查覆盖正常/负温天气、畸形响应、离线、Wi-Fi 未连接、字体预检失败、Wi-Fi 用后关闭、governor 恢复、suspend 成功/失败路径、中文界面日期/文案/中文字体选择、中文字体缺失、农历行、温度范围、无 lunar.txt 的降级，以及时间区域的 DU 局部刷新。模拟不能替代真实设备的网络、耗电及唤醒验证。`installation-manifest.json` 记录本次部署的八个时钟文件的大小和 SHA-256，包含下载后得到的 FBInk。

## 来源与许可说明

- 方案参考：[mattzzw/kindle-clock](https://github.com/mattzzw/kindle-clock)。未直接附带上游脚本；上游未提供可检测到的根目录许可证，本仓库不代替上游授予许可。
- FBInk：[NiLuJe/FBInk](https://github.com/NiLuJe/FBInk)，[1.25.0 源码](https://github.com/NiLuJe/FBInk/tree/v1.25.0)，[原作者发布帖](https://www.mobileread.com/forums/showthread.php?t=299620)。保留 `clock/FBInk-LICENSE.txt` 和 `clock/FBInk-CREDITS.txt`；相关依赖许可见致谢文件。

仓库仅包含适配代码、说明、诊断工具及模拟检查；不包含设备备份、账号资料、Wi-Fi 配置、原始运行日志或越狱安装包。
