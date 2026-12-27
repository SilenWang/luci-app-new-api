# luci-app-new-api -- LuCI shell for the new-api service.
#
# Pure text package: no compilation, no upstream download. The payload is the
# JS view, the Lua controller/view for vendor firmwares that still ship the
# old LuCI, the menu/ACL JSON, the uci-defaults firewall hook, the
# firewall-sync helper and the compiled zh-cn catalog; the ipk is assembled
# from this directory and packed with the vendored opkg-build.

PKG_NAME        := luci-app-new-api
PKG_VERSION     := 1.0.0
PKG_ARCH        := all

PKG_ROOT        := $(CURDIR)/build/root
PKG_IPK_DIR     := $(CURDIR)/build/ipk
DIST_DIR        := $(CURDIR)/../dist
IPK             := $(DIST_DIR)/$(PKG_NAME)_$(PKG_VERSION)_$(PKG_ARCH).ipk
OPKG_BUILD      := $(CURDIR)/../scripts/opkg-build

CONTROL_FILES   := files/control files/postinst files/prerm

# Fixed timestamp for every archive member, so two builds of an unchanged
# tree are byte-identical. Same pin as scripts/versions.sh and new-api/.
export SOURCE_DATE_EPOCH := 1797521644

# Files that go into the ipk, relative to this directory. Explicit rather
# than a wildcard so a stray editor backup or build artifact cannot silently
# end up on the device. `htdocs/` is LuCI's source-side name for the web root;
# luci.mk installs its content into /www, and so do we.
PAYLOAD := \
	htdocs/luci-static/resources/view/new-api/overview.js \
	root/etc/uci-defaults/90_luci-app-new-api \
	root/usr/lib/lua/luci/i18n/luci-app-new-api.zh-cn.lmo \
	root/usr/lib/lua/luci/controller/new-api.lua \
	root/usr/lib/lua/luci/view/new-api/overview.htm \
	root/usr/libexec/luci-app-new-api/sync-firewall \
	root/usr/share/luci/menu.d/luci-app-new-api.json \
	root/usr/share/rpcd/acl.d/luci-app-new-api.json

.PHONY: all verify po smoke clean distclean

all: $(IPK)

# The .lmo is committed (the device must not need python); regenerate it from
# the .po only when translating. `make po` rewrites it in place.
po:
	python3 tools/po2lmo.py po/zh-cn/$(PKG_NAME).zh-cn.po \
		root/usr/lib/lua/luci/i18n/$(PKG_NAME).zh-cn.lmo

# Pure text package: there is no service runtime to smoke-test here. The
# static checks below (make verify) are the acceptance gate; the service
# lifecycle smoke lives in new-api/.
smoke:
	@echo "luci-app-new-api: text-only package, no runtime smoke (see: make verify)"

$(IPK): $(addprefix $(CURDIR)/,$(PAYLOAD)) $(CONTROL_FILES)
	rm -rf $(PKG_ROOT) $(PKG_IPK_DIR)
	mkdir -p $(PKG_ROOT) $(PKG_IPK_DIR)/CONTROL $(DIST_DIR)
	cd $(CURDIR) && cp -a --parents $(PAYLOAD) $(PKG_ROOT)/
	mv $(PKG_ROOT)/root/* $(PKG_ROOT)/ && rmdir $(PKG_ROOT)/root
	mv $(PKG_ROOT)/htdocs $(PKG_ROOT)/www
	find $(PKG_ROOT) -type f -exec chmod 0644 {} +
	chmod 0755 $(PKG_ROOT)/etc/uci-defaults/90_luci-app-new-api
	chmod 0755 $(PKG_ROOT)/usr/libexec/luci-app-new-api/sync-firewall
	cp -a $(PKG_ROOT)/. $(PKG_IPK_DIR)/
	sed -e 's|@VERSION@|$(PKG_VERSION)|g' files/control > $(PKG_IPK_DIR)/CONTROL/control
	cp files/postinst files/prerm $(PKG_IPK_DIR)/CONTROL/
	chmod 0644 $(PKG_IPK_DIR)/CONTROL/control
	chmod 0755 $(PKG_IPK_DIR)/CONTROL/postinst $(PKG_IPK_DIR)/CONTROL/prerm
	# `-c` = gzip-tar outer container; the device opkg cannot read `ar` ipks.
	$(OPKG_BUILD) -c -o root -g root $(PKG_IPK_DIR) $(DIST_DIR)
	@echo "==> $(IPK)"

verify: $(IPK)
	./verify.sh $(IPK)

clean:
	rm -rf $(CURDIR)/build

distclean: clean
	rm -f $(IPK)
