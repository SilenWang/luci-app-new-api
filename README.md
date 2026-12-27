# luci-app-new-api

OpenWrt 移植：[QuantumNous/new-api](https://github.com/QuantumNous/new-api) ——
免 Docker 原生运行，交付 `new-api` 服务 ipk 与 `luci-app-new-api` LuCI 外壳。

目标平台：OpenWrt 21.02 / `aarch64_cortex-a53` / musl（对齐
[SilenWang/luci-app-uptimekuma](https://github.com/SilenWang/luci-app-uptimekuma)）。

## 仓库结构（建设中）

- `pixi.toml` / `pixi.lock` —— 全部工具链与任务声明（pixi first）
- `Makefile` —— 顶层入口（`make` / `make verify` / `make smoke`）
- `scripts/opkg-build` —— vendored opkg-utils 0.5.0
- `docs/build.md` —— 构建管线、上游 pin、可复现说明
- `docs/new-api.md` —— 服务 ipk：uci 配置、服务接线、备份与已知限制
- `new-api/` —— 服务 ipk（Stage 2，已完成）
- `luci-app-new-api/` —— LuCI 外壳（Stage 3）

## 快速开始

```sh
pixi install
pixi run build      # 产出 dist/new-api（arm64 静态二进制）+ dist/*.ipk
pixi run verify     # ipk 结构/control/payload 校验
pixi run smoke      # 按 ipk 布局装进 arm64 musl 容器跑完整生命周期
```

详见 [docs/build.md](docs/build.md) 与 [docs/new-api.md](docs/new-api.md)。

## License

MIT，见 [LICENSE](LICENSE)。