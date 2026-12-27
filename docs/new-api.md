# new-api 包

`new-api/` 产出 `dist/new-api_v1.0.0-rc.53-1_aarch64_cortex-a53.ipk`：单个静态
arm64 ELF（前端经 go:embed 内嵌），装到 `/opt/new-api/new-api`，附
`/etc/init.d/new-api`（procd）、`/etc/config/new-api`、`CONTROL/postinst`、
`CONTROL/prerm`。打包方式与 [luci-app-uptimekuma](https://github.com/SilenWang/luci-app-uptimekuma)
的 `uptime-kuma/` 完全对齐。

## 构建

```sh
pixi install
pixi run build      # Stage 1 二进制 + Stage 2 ipk，产出在 dist/
```

只重打 ipk（`dist/new-api` 已存在时）：`pixi run make -C new-api`。

payload 只有 3 个文件（`verify.sh` 逐一校验）：

| 路径 | 模式 | 说明 |
| --- | --- | --- |
| `/opt/new-api/new-api` | 0755 | 静态二进制，137,363,616 B |
| `/etc/init.d/new-api` | 0755 | procd 服务脚本 |
| `/etc/config/new-api` | 0644 | uci 默认配置 |

payload **不含数据目录**：`/opt/new-api/data` 由 init 在服务启动时 `mkdir -p`，
install/upgrade/remove 任何情况下都不碰它。

打包要点（都是本设备 opkg 0.4 / procd 实测踩过的坑，与 uptime-kuma 同款）：

- 外层容器必须是 gzip-tar（`scripts/opkg-build -c`）；设备端 opkg 0.4 读不了
  `ar` 格式的 ipk。
- `CONTROL/conffiles` 必须是独立文件；把 `Conffiles:` 写进 `control` 字段会被
  opkg 0.4 拒绝（`Failed to parse Conffiles line`）。
- `SOURCE_DATE_EPOCH=1797521644` 固定（与 `scripts/versions.sh` 同源），配合
  opkg-build 的 `--mtime`/`--sort=name`/`gzip -9n`，ipk 字节级可复现：两次独立
  构建 sha256 相同（见下文产物）。
- `Depends:` 留空：二进制全静态（CGO off、纯 Go SQLite 驱动），无 `PT_INTERP`、
  无 `NEEDED`，设备上不需要任何运行时包。
- `prerm` 卸载时 `stop` + `disable`（opkg 不管 `/etc/rc.d` 链接，没有它会留下
  仍占着端口的进程）；`$1 = upgrade` 时直接退出，不做任何事。
- `postinst` 在 `/etc/config/new-api` 丢失时（`opkg` 保留 conffiles 的语义之外
  的极端情况）用 `uci -q batch` 补回默认值；配置 `enabled=1` 时 `enable` +
  `start`，否则每次升级后服务都停在停止状态。

## 服务与 uci

```
config new-api 'main'
	option enabled '1'
	option host '0.0.0.0'
	option port '3000'
	option data_dir '/opt/new-api/data'
	option log_dir '/opt/new-api/data/logs'
	option sql_dsn ''
	option session_secret ''
```

| 选项 | 默认 | 映射 | 说明 |
| --- | --- | --- | --- |
| `enabled` | `1` | — | `0` 时 init 直接返回，不启动 |
| `host` | `0.0.0.0` | env `HOST` | 监听地址 |
| `port` | `3000` | env `PORT` | 监听端口 |
| `data_dir` | `/opt/new-api/data` | 进程 cwd + `SQLITE_PATH` 前缀 | SQLite 与日志的根 |
| `log_dir` | `/opt/new-api/data/logs` | `--log-dir` 参数 | new-api 自己的 `oneapi-*.log` |
| `sql_dsn` | `''` | env `SQL_DSN` | 空 = SQLite；`postgres://`/`postgresql://` = PostgreSQL；其余按 MySQL 解析 |
| `session_secret` | `''` | env `SESSION_SECRET` | 见下文"已知限制" |

init 脚本的三个实现细节：

- procd 21.02 **没有 `cwd` 参数**（写了会被静默忽略，进程留在 `/`），所以命令写成
  `/bin/sh -c "cd $data_dir && exec $PROG --log-dir $log_dir"`；`exec` 保证
  procd 管的 pid 就是二进制本身，SIGTERM 直达。
- 上游 `--log-dir` 只做一层 `os.Mkdir`（父目录必须已存在）且相对 cwd 解析，
  所以 init 先 `mkdir -p "$data_dir" "$log_dir"`。
- 上游 SQLite DSN 默认相对 cwd（`one-api.db?...WAL...`）；cwd 设为 `data_dir`
  且显式给 `SQLITE_PATH=$data_dir/one-api.db`，双保险。
- 环境变量只调一次 `procd_set_param env`（多次调用在部分 procd 版本上会互相
  覆盖）；空值照传，上游 `os.Getenv` 把 `""` 当未设置处理。

`reload_service` 就是 `restart`：new-api 不支持热加载配置。

## 数据与备份

全部状态都在 `data_dir` 下：

- `one-api.db`（外加 WAL 模式的 `one-api.db-wal` / `one-api.db-shm`）
- `logs/oneapi-<时间戳>.log`（gin 的 stdout/stderr 同时镜像到进程标准输出，
  进 logread）

备份 = 先停服务，再整目录拷 `data_dir`。运行中 `-wal` 里可能有未合并数据，
不要只热拷主库文件。`opkg` 升级/卸载不动 `data_dir`。

## 已知限制

- 服务包本身无 Web 界面；配置与控制由配套包 `luci-app-new-api`（Stage 3，
  双栈 LuCI）提供，或直接 `uci` + `/etc/config/new-api`。LAN 放行防火墙规则
  也由配套包建立并跟随（uci-defaults 钩子 + `sync-firewall`）；服务包不碰
  防火墙。
- `session_secret` 不设时，上游每次启动生成随机 `SESSION_SECRET`，**服务每次
  重启都会使所有已登录会话失效**。正式使用请设一个固定的长随机串。
- Redis 不在 uci 范围内（上游 `REDIS_CONN_STRING` 为可选加速项）；单机 SQLite
  覆盖中小规模部署。
- 二进制未压缩 ~131 MiB（解包后 134 MiB），ipk ~40 MiB；对 21.02 路由器的
  overlay 空间是个负担，属上游 Go 二进制体量，无法再裁。
- 单实例：procd `close_instance`，不做多开。

## 产物与校验

以本仓库多次独立 `pixi run build` 实测为准（Stage 2 首建 + Stage 3 收尾全量
重打）：

- ipk `new-api_v1.0.0-rc.53-1_aarch64_cortex-a53.ipk`：41,794,341 B，
  解包 134,180 KiB，sha256 `74910f7caaed552dadaa3d8d278d5ceea59f6d3eec90d6a15114f4ee687cb1c3`
  （`make distclean` 后 `pixi run build` 全量重建 sha256 一致；内嵌二进制 sha256
  `7ed8837029c1ef8c007f9f0b15e0f894dabdc1589919cca73b40da2238404e62`，
  与 `docs/build.md` 的 Stage 1 pin 一致）
  - Stage 2 审计要求给 `new-api.config`/`postinst`/`prerm` 补尾换行，
    ipk 字节随之变化；Stage 2 旧记录 41,792,556 B /
    `4ac1561df31036b0d33c7fb0c8c0f1f608e1573510f462a252493425f78baa30`
    作废，内嵌二进制不变。
- `pixi run verify`：gzip-tar 结构、control 字段（含空 `Depends:`）、
  `conffiles` 独立文件、payload 恰 3 文件、模式 755/755/644、`sh -n` init、
  uci 默认值、二进制与 `dist/new-api` sha256 一致、readelf 静态 → `OK`
- `pixi run smoke`：按 ipk 解包布局装进 arm64 容器 → `/api/status` 与 `/`
  ~5 s 内 200、`one-api.db`(+wal/shm) 生成、`oneapi-*.log` 无 fatal/panic、
  SIGTERM rc=0、重启后仍 200 且数据保留 → `SMOKE OK`；
  `SMOKE_IMAGE=alpine:3.12`（musl 1.1.24，与固件一致）同样通过