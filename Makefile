# Top-level entry point: `pixi run <task>` is the real interface; this
# Makefile is the conventional mirror (and where later stages add per-package
# ipk targets, aligned with SilenWang/luci-app-uptimekuma).
#
# Stage 1: the only artifact is dist/new-api (static arm64 binary).
# Stage 2 will add: new-api/ (service ipk). Stage 3: luci-app-new-api/.

.PHONY: all build smoke clean

all: build

build:
	pixi run build:new-api

smoke:
	pixi run smoke-new-api

clean:
	pixi run clean