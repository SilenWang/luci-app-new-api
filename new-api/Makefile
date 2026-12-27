# new-api -- QuantumNous/new-api v1.0.0-rc.53 for OpenWrt 21.02
# (aarch64_cortex-a53, musl 1.1.24).
#
# The payload is the single static arm64 binary built by Stage 1
# (`pixi run build:new-api` -> ../dist/new-api); the web frontend is embedded
# via go:embed, and the binary links no libc (CGO off, pure-Go SQLite driver),
# so the package carries no runtime dependencies at all.
#
# Packaging rules are taken verbatim from ../luci-app-uptimekuma/uptime-kuma:
# gzip-tar outer container (`opkg-build -c`), CONTROL/conffiles as a separate
# file, fixed SOURCE_DATE_EPOCH, prerm drops the rc.d links on remove.

PKG_NAME    := new-api
PKG_VERSION := v1.0.0-rc.53
PKG_RELEASE := 1
PKG_ARCH    := aarch64_cortex-a53

# Same pin as scripts/versions.sh; keeps the ipk byte-reproducible.
export SOURCE_DATE_EPOCH := 1797521644

DIST_DIR    := $(CURDIR)/../dist
BIN         := $(DIST_DIR)/new-api
PKG_ROOT    := $(CURDIR)/build/root
PKG_IPK_DIR := $(CURDIR)/build/ipk
IPK         := $(DIST_DIR)/$(PKG_NAME)_$(PKG_VERSION)-$(PKG_RELEASE)_$(PKG_ARCH).ipk
OPKG_BUILD  := $(CURDIR)/../scripts/opkg-build

STAMP_ROOT := $(CURDIR)/build/.stamp-root

.PHONY: all verify smoke clean distclean

all: $(IPK)

# Stage 1 artifact.  Built by scripts/build-new-api.sh; refuse to guess.
$(BIN):
	@echo "missing $(BIN) - run 'pixi run build:new-api' first" >&2
	@exit 1

$(STAMP_ROOT): $(BIN) files/new-api.init files/new-api.config
	rm -rf $(PKG_ROOT) $(STAMP_ROOT)
	mkdir -p $(PKG_ROOT)/opt/new-api \
		$(PKG_ROOT)/etc/init.d $(PKG_ROOT)/etc/config
	install -m 0755 $(BIN) $(PKG_ROOT)/opt/new-api/new-api
	install -m 0755 files/new-api.init $(PKG_ROOT)/etc/init.d/new-api
	install -m 0644 files/new-api.config $(PKG_ROOT)/etc/config/new-api
	# No data directory in the payload: /opt/new-api/data is created at
	# service start (init script) so install/upgrade/remove never touch it.
	chmod -R u=rwX,go=rX $(PKG_ROOT)
	touch $(STAMP_ROOT)

$(IPK): $(STAMP_ROOT) files/control files/postinst files/prerm
	rm -rf $(PKG_IPK_DIR)
	mkdir -p $(PKG_IPK_DIR)/CONTROL $(DIST_DIR)
	cp -a $(PKG_ROOT)/. $(PKG_IPK_DIR)/
	size=$$(du -sk $(PKG_ROOT) | cut -f1); \
	sed -e 's|@VERSION@|$(PKG_VERSION)-$(PKG_RELEASE)|g' \
	    -e 's|@ARCH@|$(PKG_ARCH)|g' \
	    -e "s|@SIZE@|$$size|g" \
	    files/control > $(PKG_IPK_DIR)/CONTROL/control
	chmod 0644 $(PKG_IPK_DIR)/CONTROL/control
	# Conffiles live in CONTROL/conffiles, the OpenWrt way.  A `Conffiles:`
	# field inside `control` is rejected by opkg 0.4 ("Failed to parse
	# Conffiles line"), which is the opkg this device runs.
	printf '%s\n' /etc/config/new-api > $(PKG_IPK_DIR)/CONTROL/conffiles
	chmod 0644 $(PKG_IPK_DIR)/CONTROL/conffiles
	# Uninstall hygiene: stop the daemon and drop the procd autostart link
	# before the payload is removed.
	install -m 0755 files/prerm $(PKG_IPK_DIR)/CONTROL/prerm
	install -m 0755 files/postinst $(PKG_IPK_DIR)/CONTROL/postinst
	# `-c` = gzip-tar outer container; the device opkg cannot read `ar` ipks.
	$(OPKG_BUILD) -c -o root -g root $(PKG_IPK_DIR) $(DIST_DIR)
	@echo "==> $(IPK)"

verify: $(IPK)
	./verify.sh $(IPK)

smoke: $(IPK)
	./smoke.sh $(IPK)

clean:
	rm -rf $(CURDIR)/build

distclean: clean
	rm -f $(IPK)