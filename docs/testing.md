# 验收记录

**本仓库未做真机测试**（手头没有可用的 OpenWrt 设备）。SIL-1400 的验收全部
通过下面三层离线手段完成；真机回归清单列在文末，留给后续阶段。

1. **静态断言** —— `luci-app-new-api/verify.sh`（`pixi run verify` 调用）：
   menu.d/acl.d JSON 解析、JS 语法（`node --check`）与 require 白名单、
   shell 脚本 `sh -n`、po/lmo/msgid 三方一致性（`tools/po2lmo.py --check`）、
   htm `<%:...%>` msgid 覆盖、controller `loadfile` 编译、ipk 结构/control/
   payload/ACL/防火墙语义断言。
2. **渲染 harness** —— `luci-app-new-api/tools/render-lua-view.lua`：用迷你
   luci.template 引擎 + stubs（uci/ubus/http/`luci.controller.new-api` 故意
   `error()` 以断言视图不 require controller）把老式 Lua 视图离线渲染三幕，
   逐串断言输出。
3. **本地容器冒烟** —— `pixi run smoke`：Stage 1 裸二进制 + Stage 2 ipk 按
   解包布局装进 arm64 musl 容器（alpine:3.20，另跑 alpine:3.12 = musl 1.1.24
   与固件一致）走完整生命周期。

## 验收项（SIL-1400）

| 验收项 | 验证方式 | 结果 |
| --- | --- | --- |
| `luci-app-new-api/` 包，`Architecture: all` | ipk control 字段断言 | ✅ `Architecture: all`，`Depends: luci-base` |
| 双栈：新版 JS LuCI | menu.d/acl.d JSON 解析 + `node --check` + require 白名单 + 路径注册断言 | ✅ 全过 |
| 双栈：老式 Lua LuCI | controller `loadfile` 编译 + 视图三幕渲染 harness | ✅ 全过 |
| 菜单 Services → New API | menu.d 与 Lua controller 均注册 `admin/services/new-api`（order 60） | ✅（静态） |
| 状态/PID/监听地址/数据目录 | render(running)：`PID 1234`、`0.0.0.0:3000`、`/opt/new-api/data`、状态绿 `#2e7d32` | ✅ |
| 启动/停止/重启 | ACL write 范围 + control 表单 action 断言；真机行为未测 | ✅（静态） |
| 编辑端口/监听地址/数据目录 + apply | render(err)：`Invalid value for` 校验提示；uci 单 cursor `c:commit("new-api")` 断言；`sync-firewall` 跟随 `dest_port` 断言 | ✅（静态） |
| 日志 tail | render：`logread` 调用 + 假日志行 `RENDER-HARNESS-FAKE-LOG-LINE` 渲染 | ✅（静态） |
| 打开面板 | render(running)：面板链接 `http://192.168.1.50:3000/` | ✅ |
| zh-cn 翻译 | `po2lmo.py --check`：53 个 msgid / 52 条译文；JS 38 个 + htm 23 个 msgid（去重后并入 po）全覆盖 | ✅ |
| postinst/prerm 卫生 | `sh -n` + 断言：uci-defaults 钩子、LAN-only 防火墙规则、LuCI 双缓存清理、rpcd 重启 | ✅ |
| `pixi run build` 构建所有包 | exit 0；`dist/` = 1 二进制 + 2 ipk | ✅（见下） |
| `pixi run verify` 全链 | exit 0；33 条 `ok` + 两个 `OK` | ✅（见下） |
| `pixi run smoke` 串 Stage 1/2 | exit 0；2× `SMOKE OK`（3.20）+ 2× `SMOKE OK`（3.12 加跑） | ✅（见下） |

## 实测数字（本机，2026-12-28）

| 命令 | exit code | 关键输出 |
| --- | --- | --- |
| `pixi run build` | **0** | `dist/new-api` 137,363,616 B，sha256 `7ed8837029c1ef8c007f9f0b15e0f894dabdc1589919cca73b40da2238404e62`（与 Stage 1/2 pin 逐字节一致）；两个 ipk 见下 |
| `pixi run verify` | **0** | 33 条 `ok` 断言 + new-api `OK` + luci-app-new-api `OK` |
| `pixi run smoke` | **0** | Stage 1 二进制：alpine:3.20，~5 s 应答，`/api/status` 与 `/` 均 200 → `SMOKE OK`；new-api ipk：同上 + SIGTERM rc=0、重启后 ~3 s 再 200 → `SMOKE OK`；luci-app-new-api 纯文本包 no-op |
| `SMOKE_IMAGE=alpine:3.12`（加跑） | **0** | alpine 3.12.12（musl 1.1.24，与固件一致）：两段均 `SMOKE OK` |

产物：

- `dist/new-api_v1.0.0-rc.53-1_aarch64_cortex-a53.ipk`：41,794,341 B，
  sha256 `74910f7caaed552dadaa3d8d278d5ceea59f6d3eec90d6a15114f4ee687cb1c3`
  （Stage 2 审计要求的三个文件尾换行修复后字节变化，旧值
  `4ac1561d...` 作废；内嵌二进制 sha256 不变）
- `dist/luci-app-new-api_1.0.0_all.ipk`：12,965 B，8 个 payload 文件，
  sha256 `0bac3b354f0f770d2ab3e3af514156985dbd02b6c0bf06f8342f91f5291c0f75`
- 可复现性：`make distclean`（清空 build/ 与 dist/）后 `pixi run build`
  全量重建，三件产物（二进制 + 两个 ipk）sha256 与上表逐一完全一致

## LuCI 验证细节

- `verify.sh` 对 ipk 解包后的 payload 逐文件断言：两套 LuCI 注册同一路径
  `{"admin","services","new-api"}` / `admin/services/new-api`；保存动作必须
  单 cursor（`c:commit("new-api")`，禁 `cfg_set`）；uci-defaults 只建 LAN
  规则、回环跳过、`enabled=0` 不建；`sync-firewall` 必须 set/delete
  `dest_port` 且失败不阻塞；payload 无 root/htdocs 越界路径；模式 0644/0755。
- 渲染 harness 三幕：running（状态/面板/表单/日志全要素）、stopped+msg
  （红 `#c62828` + 动作提示，且无绿）、stopped+err（`Invalid value for`
  压过动作提示）。harness 自身曾有一个 `pcdata` 多返回值 bug（`gsub` 的
  匹配计数被 `io.write` 追加成尾随 `0`），已修（返回值加括号截断）。
- i18n：`po/zh-cn/*.po` 53 个 msgid；`New API` 为恒等翻译按 po2lmo 惯例不进
  lmo，故 lmo 52 条；JS（单引号 `_()`）与 htm（`<%:...%>`）的 msgid 全部
  在 po 中，`--check` 通过。

## 真机回归清单（TODO）

拿到 OpenWrt 21.02 / aarch64_cortex-a53 设备后按此清单回归：

1. `opkg install` 两个 ipk：exit 0、无依赖冲突；`rpcd-mod-file` 缺失时页面
   按钮的报错形态是否符合 README 描述。
2. 菜单 Services → New API 出现；老固件（bootstrap）与带 luci.js 固件各看
   一次（本包双栈，固件用哪套渲染哪套）。
3. 状态区：PID / 监听地址 / 数据目录与 `uci show new-api`、`netstat` 一致。
4. 启动/停止/重启：端口随状态监听/断开；`logread` 有 procd 打标日志。
5. 改端口 3000→3001：`uci get new-api.main.port`、`netstat`、
   `firewall.new_api.dest_port` 三处同步；LAN 客户端可访问新端口。
6. 监听地址改 127.0.0.1：防火墙规则被删除；改回 0.0.0.0 规则重建。
7. 保存非法值（端口 99999）：页面红字 `Invalid value for`，uci 不落盘。
8. 升级/卸载：postinst 清缓存后页面即刷新；prerm 删防火墙规则、
   `data_dir` 与 conffile 保留。
9. 冷启动：重启后服务自启、`one-api.db` 在、会话保持（需固定
   `session_secret`）。

## 已知限制

- 无真机验证（上表全为离线手段）；`rpcd-mod-file` 非硬依赖，缺装时页面
  控制类按钮不可用（README 已写明前置）。
- 渲染 harness 是迷你模板引擎，不覆盖 LuCI 真实 dispatch/主题差异；只用于
  视图逻辑与文案断言。
- 其余服务侧限制见 [docs/new-api.md](docs/new-api.md#已知限制)。