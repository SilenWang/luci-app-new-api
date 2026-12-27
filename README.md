# luci-app-new-api

OpenWrt 移植：[QuantumNous/new-api](https://github.com/QuantumNous/new-api) ——
免 Docker 原生运行，交付 `new-api` 服务 ipk 与 `luci-app-new-api` LuCI 外壳。

目标平台：OpenWrt 21.02 / `aarch64_cortex-a53` / musl（对齐
[SilenWang/luci-app-uptimekuma](https://github.com/SilenWang/luci-app-uptimekuma)）。

## 仓库结构（建设中）

- `pixi.toml` / `pixi.lock` —— 全部工具链与任务声明（pixi first）
- `Makefile` —— 顶层入口（后续 stage 往里加包）
- `scripts/opkg-build` —— vendored opkg-utils 0.5.0
- `docs/build.md` —— 构建管线、上游 pin、可复现说明
- `new-api/` —— 服务 ipk（Stage 2）
- `luci-app-new-api/` —— LuCI 外壳（Stage 3）

## 快速开始

```sh
pixi install
pixi run build:new-api   # 产出 dist/new-api（arm64 静态二进制）
pixi run smoke-new-api   # docker arm64 musl 容器冒烟
```

详见 [docs/build.md](docs/build.md)。

## License

MIT，见 [LICENSE](LICENSE)。