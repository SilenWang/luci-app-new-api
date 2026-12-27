# Top-level entry point: `pixi run <task>` is the real interface; this
# Makefile is the conventional mirror, per package (same layout as
# SilenWang/luci-app-uptimekuma).
#
# Stage 1: dist/new-api static arm64 binary (scripts/build-new-api.sh)
# Stage 2: new-api/ service ipk (this tree)
# Stage 3 will add luci-app-new-api/ here.

PACKAGES := new-api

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

smoke:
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
	rm -rf build dist
