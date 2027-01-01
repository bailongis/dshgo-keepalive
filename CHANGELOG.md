# 更新记录

## 1.6.3 · versionCode 14

- HTTP 探测区分工具执行失败与目标异常：curl 退出 126/127 或选项错误、nc/timeout 无法执行时返回 `unverified`，不再误报引擎无响应；并保留真实连接失败与超时的异常判断。
- 修复仅监听 IPv6 `::1` 时 HTTP 探测仍访问 `127.0.0.1` 导致误报无响应的问题；双栈时依次尝试 IPv4/IPv6 回环。
- 多个同 UID 引擎使用不同端口时优先选择配置端口；无法确定目标时标记 `unknown`，跳过自动强停与自动重启。
- `/proc` 读取失败或进程端口无法确认时返回 `unknown`，不把备用端口未监听误判为可自动强停；补充 BusyBox/系统 applet 查找与服务脚本 PATH。
- WebUI 桥接不可用或命令失败时保留明确报错，重复状态查询错误不再拼接两次。
- 合并协作审查：残缺或不可读的 TCP 表直接返回 `unknown`；`pidof` 区分进程不存在与工具查询失败，并保留同 UID 的 `ps` 回退；降低 `MAX_RESTARTS` 时正确计算限流；限流期间仍按正常巡检间隔检查；自动恢复前复核端口与后端变化。
- 补充 HTTP 工具失败、残缺 TCP 表、`pidof`/`ps` 可用性、IPv6 探测、多端口歧义、`/proc` 不可读和限流延迟的回归测试，共 21 项。

## 1.6.2 · versionCode 13

- 修复新版 DSH 引擎入口 `@deepseek-ai/dsh/lib/bin.js` 未被识别，导致动态端口只能回退到备用端口的问题；仍要求进程带 `web` 和 `--port`。
- 修复纯 IPv6 `::1` 监听被当作未知的问题，并保留 IPv4/IPv6 双表读取。
- 修复空白 Doze 白名单被当作读取失败、`pidof` 缺失时缺少应用进程回退、后端字段为空的问题。
- 修复“暂停至重启”在开机计时超过 2^31-1 秒后失效、巡检刚启动时心跳被误报超时、空原因值显示为空的问题。
- 增加动态端口、IPv6、空白白名单和进程回退的回归测试。配置、系统设置备份和恢复限流格式保持兼容。

## 1.6.0 · versionCode 11

- 手动检查改为只读。强制重启单独确认，自动重启须在当前进程上观察到过健康引擎。
- 新增本机 UID、IPv4/IPv6 监听检查、端口参数识别和可选 HTTP 探测。无法判断、归属冲突时跳过自动强停。
- 巡检使用开机计时，增加冷却、滚动窗口、暂停、心跳和单实例校验。关闭巡检后停止后台循环。
- 系统设置逐项存档和回读，关闭或卸载时尽力还原。全局 phantom 调整在新安装时默认关闭，删去强制 inactive 和 rare 的关闭逻辑。
- 模块目录外私有存储，白名单解析配置，临时文件原子替换，日志轮转。安装时保留 1.5.0 配置，升级完成前不终止旧版进程。
- WebUI 增加深色模式、限流状态、失败记录、还原确认和可撤销的一键保护。增加构建工具和离线测试。

升级提醒：旧版未记录修改前的系统值。1.6.0 不会猜测旧值。卸载前请在主用户已解锁时执行“停用保活并还原系统设置”。

## v1.5.0
- 适配 DSH Go 2.3.x 引擎自重启、手动停止与“直接启动本机引擎”模式：
- 新增 `APP_RELAUNCH`（默认 1）：App 进程缺失时才拉起。
- 新增 `ENGINE_RESTART`（默认 0）：App 存活但引擎掉线时默认不强制重启，避免与手动停止/引擎自更新/设置重启冲突；需要时可在 WebUI 打开。
- watchdog 跟踪 App PID 变化重置宽限与失败计数，不再在引擎短暂重启时误杀。
- 新增 `GRACE`（默认 180 秒）、`FAIL_THRESHOLD`（默认 2 次连续失败）、`PORT`（默认 3080）可配置。
- 新增 `direct` 策略：无 PRoot/tawcroot 进程、仅监听端口时识别为直接引擎。
- phantom 设置命令失败时写日志，便于排查 Android 17 限制。
- WebUI 显示引擎端口、连续失败次数/阈值，并可修改端口、启动宽限与连续失败阈值。
- watchdog 逻辑合并进 `control.sh watch`，减少重复代码。
- 兼容旧 config.conf：缺失的新键使用默认值。

## v1.4.4
- 修复 tawcroot 下把 watchdog 自身误判为引擎的问题：优先检查 3080 端口，再回退进程名。
- 修复 strategyMatch 在 backend=auto 时误报“策略不匹配”。
- service.sh 启动时清理所有旧 watchdog，不再只依赖可能过期的 pid 文件。
- 关闭“被清理后自动拉起”时，同时恢复 START_FOREGROUND 与 set-inactive。
- module.prop 作者改回 bailongis。
- 增加 `update.json` 与 `updateJson`，KernelSU 管理器可直接检查更新。
- 升级包不再覆盖 `config.conf`；`customize.sh` 会在安装时停掉旧 watchdog。

## v1.4

- WebUI 新增运行策略：自动 / PRoot / tawcroot
- 自动模式同时识别 `libproot.so` 与 `libtawcroot.so`
- watchdog 与 control.sh 共用策略配置，按所选后端判断引擎是否掉线
- WebUI 改为白色主题，去掉作者名与无关装饰，只保留功能
- `config.conf` 新增 `STRATEGY=auto`

## v1.3

- 新增 WebUI 管理界面（`webroot/`），模块页点“打开”即可操作
- 新增开关：phantom 限制、Doze 白名单、省电无限制、SwipeUpClean 保护、自动检查
- 自动检查间隔可自定义（30–3600 秒），watchdog 每次循环读取配置
- 新增“一键锁定”：Doze + 省电无限制 + phantom + 自动拉起
- 新增“显示高级设置”开关，简洁/完整两种界面
- 新增“立即检查”“启动 DSH”“系统应用设置”“查看日志”按钮
- 作者改为 bailongis
- 配置集中到 `config.conf`，WebUI 与 service.sh 共用

## v1.2

- watchdog 使用 setsid 脱离终端
- 启动 180 秒后检查 `libproot` 引擎，缺失则 force-stop 后重启 App
- 修复日志权限

## v1.1

- 首次加入 Doze 白名单、后台 appops、active bucket
- 加入基础 watchdog

## v1.0

- 初始版本
