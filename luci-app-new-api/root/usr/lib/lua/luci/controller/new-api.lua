-- LuCI controller for the Lua (pre-JS) LuCI builds.
--
-- Vendor firmwares built from the 21.02 tree sometimes still ship the old Lua
-- LuCI: no /www/luci-static/resources/luci.js, theme = bootstrap, every page
-- registered from /usr/lib/lua/luci/controller/*.lua.  On those, menu.d and the
-- JS view are ignored, so the page has to exist in this form too.  Modern LuCI
-- ignores this file and uses menu.d + resources/view instead; both forms ship
-- in the package and each runtime picks the one it understands.
--
-- The file name carries a hyphen (new-api.lua) on purpose: it is the name the
-- old dispatcher maps onto the "admin/services/new-api" request path.  Lua
-- module names are opaque strings, so the hyphen is safe.

module("luci.controller.new-api", package.seeall)

local dispatcher = require "luci.dispatcher"
local http = require "luci.http"
local sys = require "luci.sys"
local util = require "luci.util"
local fs = require "nixio.fs"

local INIT = "/etc/init.d/new-api"

local function cfg(opt, default)
	local cursor = require("luci.model.uci").cursor()
	local value = cursor:get("new-api", "main", opt)
	return (value == nil or value == "") and default or value
end

function index()
	local page = entry({"admin", "services", "new-api"},
		template("new-api/overview"), _('New API'), 60)
	page.acl_depends = { "luci-app-new-api" }

	entry({"admin", "services", "new-api", "control"}, call("action_control"), nil).leaf = true
	entry({"admin", "services", "new-api", "save"}, call("action_save"), nil).leaf = true
end

-- State used by the view.
function status()
	local running, pid = false, nil
	local ok, res = pcall(util.ubus, "service", "list", { name = "new-api" })

	if ok and type(res) == "table" and type(res["new-api"]) == "table" then
		for _, instance in pairs(res["new-api"].instances or {}) do
			if instance.running then
				running = true
				pid = instance.pid
			end
		end
	end

	return {
		installed = fs.access(INIT),
		running = running,
		pid = pid,
		host = cfg("host", "0.0.0.0"),
		port = cfg("port", "3000"),
		data_dir = cfg("data_dir", "/opt/new-api/data"),
	}
end

function logtail()
	return sys.exec("logread -e new-api 2>/dev/null | tail -n 40")
end

local function back(query)
	http.redirect(dispatcher.build_url("admin/services/new-api") .. (query or ""))
end

function action_control()
	local what = http.formvalue("do")
	local target = (what == "stop" or what == "restart") and what or "start"
	sys.call(INIT .. " " .. target .. " >/dev/null 2>&1")
	back("?msg=" .. http.urlencode(target))
end

function action_save()
	local port     = http.formvalue("port") or ""
	local host     = http.formvalue("host") or ""
	local data_dir = http.formvalue("data_dir") or ""

	local err
	local pnum = tonumber(port)

	if port ~= "" and (not pnum or pnum < 1 or pnum > 65535 or not port:match("^%d+$")) then
		err = "port"
	elseif data_dir ~= "" and not data_dir:match("^/") then
		err = "data_dir"
	elseif data_dir ~= "" and data_dir:match("^/tmp") then
		err = "tmpfs"
	end

	if err then
		back("?err=" .. http.urlencode(err))
		return
	end

	-- One cursor for the whole write. A cursor keeps the staged changes in
	-- process memory, so `cursor():set(...)` followed by `cursor():commit()`
	-- on a *different* cursor commits nothing at all (and still returns
	-- success) -- that is exactly how "Save & apply" used to lie.
	local c = require("luci.model.uci").cursor()
	if port ~= "" then c:set("new-api", "main", "port", port) end
	if host ~= "" then c:set("new-api", "main", "host", host) end
	if data_dir ~= "" then c:set("new-api", "main", "data_dir", data_dir) end
	c:commit("new-api")

	sys.call(INIT .. " restart >/dev/null 2>&1")
	-- Keep the LAN rule on the new port, same helper the JS view calls.
	sys.call("/usr/libexec/luci-app-new-api/sync-firewall >/dev/null 2>&1")
	back("?msg=saved")
end
