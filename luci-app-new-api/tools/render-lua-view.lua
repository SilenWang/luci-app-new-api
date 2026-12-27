#!/usr/bin/env lua
--[[
 * Offline render harness for the Lua (pre-JS) LuCI view.
 *
 * Vendor firmwares that still ship the old Lua LuCI cannot be tested here, so
 * this harness renders root/usr/lib/lua/luci/view/new-api/overview.htm the
 * way luci.template.lua would -- mini template engine, same tag syntax:
 *
 *   <%+name%>   include (header/footer -> minimal page stubs)
 *   <%-- ... --%>  comment, skipped
 *   <%:msgid%>  translation  -> write(_(msgid))
 *   <%=expr%>   raw output   -> write(expr)   (the view escapes via pcdata)
 *   <%code%>    Lua code, run as-is
 *
 * The whole file is compiled as ONE chunk, so `local`s declared inside the
 * view's leading <% ... %> block stay visible to the rest of the template --
 * exactly like the real parser.
 *
 * The LuCI APIs the view touches are stubbed through package.preload:
 *   luci.http        formvalue/getenv, driven by the environment below
 *   luci.model.uci   cursor():get() over an in-memory config
 *   luci.util        ubus("service","list") -> a fixed reply
 *   luci.sys         exec() -> one fake logread line
 *
 * Scenarios (environment variables):
 *   RENDER_SCENARIO   running (default) | stopped
 *   RENDER_FORM_MSG   value for formvalue("msg")   (e.g. "saved")
 *   RENDER_FORM_ERR   value for formvalue("err")   (e.g. "port")
 *   RENDER_HTTP_HOST  HTTP_HOST, default "192.168.1.50:80"
 *
 * Usage: lua tools/render-lua-view.lua root/usr/lib/lua/luci/view/new-api/overview.htm
 *
 * verify.sh runs this twice (running / stopped+msg) and greps the output for
 * the markers that prove the page wired up: title, panel URL, form actions,
 * data directory, log tail, running/stopped colour.
]]

local view_path = assert(arg and arg[1], "usage: render-lua-view.lua <view.htm>")

local scenario = os.getenv("RENDER_SCENARIO") or "running"
local form_msg = os.getenv("RENDER_FORM_MSG")
local form_err = os.getenv("RENDER_FORM_ERR")
local http_host = os.getenv("RENDER_HTTP_HOST") or "192.168.1.50:80"

-- In-memory UCI state for the render; the view only reads.
local uci_values = {
	host = "0.0.0.0",
	port = "3000",
	data_dir = "/opt/new-api/data",
}

-- Fixed ubus reply for `service list`.
local service_reply
if scenario == "stopped" then
	service_reply = {}
else
	service_reply = {
		["new-api"] = {
			instances = {
				["new-api"] = { running = true, pid = 1234 },
			},
		},
	}
end

local fake_log_line =
	"Dec 17 15:00:00 new-api[1234]: RENDER-HARNESS-FAKE-LOG-LINE " ..
	"(gin mirrored to stdout, captured by procd)"

--[[ ------------------------------------------------------------ stubs ]]

package.preload["luci.http"] = function()
	return {
		formvalue = function(name)
			if name == "msg" then return form_msg end
			if name == "err" then return form_err end
			return nil
		end,
		getenv = function(name)
			if name == "HTTP_HOST" then return http_host end
			return nil
		end,
		urlencode = function(s) return (tostring(s):gsub(" ", "%%20")) end,
		redirect = function(_) end,
	}
end

package.preload["luci.model.uci"] = function()
	return {
		cursor = function()
			return {
				get = function(_, config, section, option)
					assert(config == "new-api" and section == "main",
						"unexpected uci read: " .. tostring(config) .. "." ..
						tostring(section) .. "." .. tostring(option))
					return uci_values[option]
				end,
			}
		end,
	}
end

package.preload["luci.util"] = function()
	return {
		ubus = function() return service_reply end,
	}
end

package.preload["luci.sys"] = function()
	return {
		exec = function() return fake_log_line end,
	}
end

-- The view must not require the controller module (self-contained on
-- purpose); assert that if it ever does, the harness says so loudly instead
-- of silently succeeding.
package.preload["luci.controller.new-api"] = function()
	error("the view must not require the controller module")
end

--[[ ------------------------------------------------- mini template ]]

local function quote(s)
	s = s:gsub("\\", "\\\\"):gsub("\"", "\\\"")
	s = s:gsub("\n", "\\n"):gsub("\r", "\\r")
	return "\"" .. s .. "\""
end

local function compile(src)
	local out = {}
	local pos = 1

	while true do
		local open = src:find("<%", pos, true)
		if not open then
			out[#out + 1] = "write(" .. quote(src:sub(pos)) .. ")"
			break
		end

		if open > pos then
			out[#out + 1] = "write(" .. quote(src:sub(pos, open - 1)) .. ")"
		end

		local tag = src:sub(open + 2, open + 2)

		if tag == "+" then
			-- <%+include%>
			local close = assert(src:find("%>", open, true),
				"unterminated <%+ tag")
			local name = src:sub(open + 3, close - 1):gsub("^%s+", ""):gsub("%s+$", "")
			out[#out + 1] = "__include(" .. quote(name) .. ")"
			pos = close + 2
		elseif tag == "-" then
			-- <%-- comment --%>
			local close = assert(src:find("--%>", open, true),
				"unterminated <%-- comment")
			pos = close + 4
		elseif tag == ":" then
			-- <%:msgid%>
			local close = assert(src:find("%>", open, true),
				"unterminated <%: tag")
			local msgid = src:sub(open + 3, close - 1)
			out[#out + 1] = "write(_(" .. quote(msgid) .. "))"
			pos = close + 2
		elseif tag == "=" then
			-- <%=expr%>
			local close = assert(src:find("%>", open, true),
				"unterminated <%= tag")
			local expr = src:sub(open + 3, close - 1)
			out[#out + 1] = "write(" .. expr .. ")"
			pos = close + 2
		else
			-- <%code%>
			local close = assert(src:find("%>", open, true),
				"unterminated <% tag")
			out[#out + 1] = src:sub(open + 2, close - 1)
			pos = close + 2
		end
	end

	return table.concat(out, "\n")
end

--[[ ------------------------------------------------------- render ]]

local fh = assert(io.open(view_path, "r"))
local src = fh:read("*a")
fh:close()

local env = setmetatable({
	write = io.write,
	_ = function(msgid) return msgid end,
	pcdata = function(s)
		s = tostring(s)
		s = s:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;")
		-- parens: gsub also returns a match count; write(expr) would
		-- otherwise receive (string, count) and append the count digit.
		return (s:gsub("\"", "&quot;"))
	end,
	url = function(...)
		return "/" .. table.concat({ ... }, "/")
	end,
	__include = function(name)
		if name == "header" then
			io.write("<!DOCTYPE html><html><head><title>render-harness</title>" ..
				"</head><body>\n")
		elseif name == "footer" then
			io.write("</body></html>\n")
		else
			error("unknown include: " .. tostring(name))
		end
	end,
}, { __index = _G })

local chunk = assert(load(compile(src), "view:" .. view_path, "t", env))
chunk()
