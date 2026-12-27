# Top-level entry point: `pixi run <task>` is the real interface; this
# Makefile is the conventional mirror, per package (same layout as
# SilenWang/luci-app-uptimekuma).
#
# Stage 1: dist/new-api static arm64 binary (scripts/build-new-api.sh)
# Stage 2: new-api/ service ipk (this tree)
# Stage 3: luci-app-new-api/ dual-stack LuCI shell (this tree)

PACKAGES := new-api luci-app-new-api

.PHONY: all binary packages $(PACKAGES) verify smoke clean distclean

all: binary packages

# Stage 1: the static arm64 binary (frontend via bun, backend via go).
binary:
	pixi run build:new-api

# Stage 2: one subdirectory per package; each builds its own ipk.
packages: $(PACKAGES)

$(PACKAGES):
	$(MAKE) -C $@

verify:
	@for pkg in $(PACKAGES); do \
		$(MAKE) -C $$pkg verify || exit 1; \
	done

# Stage 1 smoke (bare binary in an arm64 musl container), then the per-package
# smokes: new-api/ re-walks the service lifecycle from the packed ipk, and
# luci-app-new-api/ is text-only, so its smoke is a no-op echo.
smoke:
	sh scripts/smoke-arm64.sh
	@for pkg in $(PACKAGES); do \
		$(MAKE) -C $$pkg smoke || exit 1; \
	done

clean:
	@for pkg in $(PACKAGES); do \
		$(MAKE) -C $$pkg clean || exit 1; \
	done

distclean:
	@for pkg in $(PACKAGES); do \
		$(MAKE) -C $$pkg distclean || exit 1; \
	done
	# The go module cache under build/ is partly read-only (0555 dirs);
	# chmod first or rm cannot empty it and this target exits 1.
	chmod -R u+w build 2>/dev/null || true
	rm -rf build dist
