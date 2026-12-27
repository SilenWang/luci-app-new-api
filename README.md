# luci-app-new-api

OpenWrt 移植：[QuantumNous/new-api](https://github.com/QuantumNous/new-api) ——
免 Docker 原生运行。交付两个 ipk：

- `new-api` —— 服务包：静态 arm64 二进制 + procd 服务 + uci 配置（Stage 2）
- `luci-app-new-api` —— LuCI 外壳包，双栈（新版 JS LuCI + 老式 Lua LuCI，
  Stage 3）

目标平台：OpenWrt 21.02 / `aarch64_cortex-a53` / musl（对齐
[SilenWang/luci-app-uptimekuma](https://github.com/SilenWang/luci-app-uptimekuma)）。

## 安装

在路由器上按顺序装（先服务、后 LuCI 外壳；外壳的 uci-defaults 钩子依赖
`/etc/config/new-api` 已存在）：

```sh
opkg install new-api_v1.0.0-rc.53-1_aarch64_cortex-a53.ipk
opkg install luci-app-new-api_1.0.0_all.ipk
```

装完即得：`/etc/init.d/new-api`（procd，默认自启）、`/etc/config/new-api`
（uci 默认段 `main`）、LuCI 菜单 **Services → New API**。

**前置依赖 `rpcd-mod-file`**：LuCI 页面的启动/停止/日志/打开面板按钮经
rpcd 的 `call("file", ...)` 执行（`/etc/init.d/new-api`、`logread`、
`/usr/libexec/luci-app-new-api/sync-firewall`）。厂商固件未必预装它，缺
的时候页面按钮会报错。本包**故意不把它写成硬 `Depends:`**（厂商固件没有
可用的 opkg 源，硬依赖会让整包安装失败），请自行从固件自带软件源安装：

```sh
opkg install rpcd-mod-file   # 仅当固件未预装时
```

## LuCI 使用

- 菜单：**Services → New API**（`/admin/services/new-api`）。新旧两套 LuCI
  注册同一路径：有 `/luci-static/resources/luci.js` 的固件走 JS 视图
  （`htdocs/luci-static/resources/view/new-api/overview.js` + menu.d/acl.d），
  bootstrap 老固件（如参考机 photonicat `R21.8.6`）走 Lua controller +
  `overview.htm`。同一个 ipk 双栈齐备。
- 页面能力：运行状态（running/stopped、PID、监听地址、数据目录）、
  启动/停止/重启、编辑 端口/监听地址/数据目录 并 Save & apply（uci 写入 +
  服务重启 + 防火墙跟随）、日志 tail（`logread`，procd 打标 `new-api`）、
  打开面板（跳转 `http://<监听地址>:<端口>/`）。
- 防火墙：首次安装由 uci-defaults 钩子建一条 LAN → 3000/tcp 的放行规则
  （`firewall.new_api`）；页面改端口后 `sync-firewall` 自动跟随
  `dest_port`；监听地址改成回环时删除该规则。服务包本身不碰防火墙。
- 中文界面：自带 `luci-app-new-api.zh-cn.lmo`（zh-cn，52 条译文）。
- 升级/卸载：postinst/prerm 会清 LuCI 两级缓存并重启 rpcd；卸载只删防火墙
  规则，`data_dir` 与 conffile 保留。

## 数据目录与备份

全部状态在 `data_dir`（默认 `/opt/new-api/data`）下：`one-api.db`（+ WAL 的
`-wal`/`-shm`）与 `logs/`。**备份 = 先停服务，再整目录拷贝**；运行中
`-wal` 里可能有未合并数据，不要只热拷主库。`opkg` 升级/卸载不碰 `data_dir`。
细节见 [docs/new-api.md](docs/new-api.md)。

## 已知限制

- **未做真机验证**：本仓库全部验收为离线静态断言 + 渲染 harness + arm64
  容器冒烟，逐条记录在 [docs/testing.md](docs/testing.md)。
- `session_secret` 留空时，每次重启都会使已登录会话失效；正式使用请设固定
  长随机串。
- 二进制未压缩 ~131 MiB（解包后 134 MiB），服务 ipk ~40 MiB，对 21.02 路由
  器的 overlay 是负担，属上游 Go 体量，无法再裁。
- Redis 不在 uci 范围；单实例（procd `close_instance`）。

完整清单见 [docs/new-api.md](docs/new-api.md#已知限制)。

## 仓库结构

- `pixi.toml` / `pixi.lock` —— 全部工具链与任务声明（pixi first）
- `Makefile` —— 顶层入口（`make` / `make verify` / `make smoke` / `make clean`）
- `scripts/` —— 上游 pin（`versions.sh`）、vendored `opkg-build`、构建/冒烟脚本
- `new-api/` —— 服务 ipk（Stage 2）
- `luci-app-new-api/` —— LuCI 外壳 ipk（Stage 3，含 `verify.sh` 与渲染 harness）
- `docs/build.md` —— 构建管线、上游 pin、可复现说明
- `docs/new-api.md` —— 服务包：uci、服务接线、备份与已知限制
- `docs/testing.md` —— 验收记录（逐条命令 + 实测数字）

## 快速开始（构建）

```sh
pixi install
pixi run build      # dist/new-api（arm64 静态二进制）+ dist/ 两个 ipk
pixi run verify     # 两个 ipk 的结构/control/payload/i18n/渲染断言
pixi run smoke      # Stage 1 二进制冒烟 + Stage 2 ipk 生命周期（arm64 容器）
pixi run clean      # 清 build/ 与 dist/
```

详见 [docs/build.md](docs/build.md) 与 [docs/testing.md](docs/testing.md)。

## License

MIT，见 [LICENSE](LICENSE)。