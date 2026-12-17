--[[--
Kindle ISC Remote -- synchronous HTTP client (LuaSocket).

Plain HTTP for the LAN (Stellarium 8090 / ISC Info Server 8091),
HTTP or HTTPS for self-update downloads. Every request has a short
timeout so a dead host cannot freeze the UI for long. A fresh ltn12
sink is created per request: reusing one across redirects fails
(learned on device in astroframe).
--]]--

local Client = {}

Client.TIMEOUT = 3 -- seconds, default for a single request
-- Short timeout for liveness probes / reconnect attempts
-- (v0.3.7): on a LAN a live host answers in milliseconds, so
-- 1s is generous, and a dead host must not freeze the UI.
Client.PROBE_TIMEOUT = 1

local function request(url, opts)
    opts = opts or {}
    local is_https = url:sub(1, 6) == "https:"
    local ok_mod, http = pcall(require,
        is_https and "ssl.https" or "socket.http")
    if not ok_mod then
        return nil, "http module unavailable"
    end
    local ltn12 = require("ltn12")
    if http.TIMEOUT then
        http.TIMEOUT = opts.timeout or Client.TIMEOUT
    end
    local chunks = {}
    local req = {
        url = url,
        sink = ltn12.sink.table(chunks),
        redirect = false,
        headers = {
            ["User-Agent"] = "iscremote (Kindle PW3)",
        },
    }
    if opts.body then
        req.method = "POST"
        req.source = ltn12.source.string(opts.body)
        req.headers["Content-Type"] =
            "application/x-www-form-urlencoded"
        req.headers["Content-Length"] = tostring(#opts.body)
    end
    if opts.headers then
        for k, v in pairs(opts.headers) do
            req.headers[k] = v
        end
    end
    local ok, code, headers = http.request(req)
    if not ok then
        return nil, tostring(code)
    end
    return table.concat(chunks), code, headers
end

-- GET. Returns body on HTTP 200, else nil and an error string.
function Client.get(url, timeout)
    local body, code = request(url, { timeout = timeout })
    if body == nil then
        return nil, code
    end
    if code ~= 200 then
        return nil, "HTTP " .. tostring(code)
    end
    return body
end

-- GET following redirects (GitHub release assets). Longer timeout
-- for zip downloads.
function Client.get_follow(url, timeout)
    for _ = 1, 6 do
        local body, code, headers = request(url, {
            timeout = timeout or 30,
            headers = { ["Accept"] = "application/vnd.github+json" },
        })
        if body == nil then
            return nil, code
        end
        if code == 200 then
            return body
        end
        local location = headers
            and (headers.location or headers.Location)
        if (code == 301 or code == 302 or code == 303
            or code == 307 or code == 308) and location then
            url = location
        else
            return nil, "HTTP " .. tostring(code)
        end
    end
    return nil, "redirect loop"
end

local function escape(s)
    local ok, urlmod = pcall(require, "socket.url")
    if ok and urlmod and urlmod.escape then
        return urlmod.escape(s)
    end
    return (s:gsub("([^%w%-%_%.%~])", function(c)
        return string.format("%%%02X", c:byte())
    end))
end

-- POST a form built from an ordered list of {key, value} pairs.
-- Returns body on HTTP 200, else nil and an error string. Note:
-- for /api/scripts/direct an "ok" body only means the script was
-- accepted, not that it ran successfully (SPEC section 7).
function Client.post_form(url, pairs_list, timeout)
    local parts = {}
    for _, kv in ipairs(pairs_list) do
        parts[#parts + 1] = escape(kv[1]) .. "=" .. escape(kv[2])
    end
    local body, code = request(url, {
        body = table.concat(parts, "&"),
        timeout = timeout,
    })
    if body == nil then
        return nil, code
    end
    if code ~= 200 then
        return nil, "HTTP " .. tostring(code)
    end
    return body
end

--------------------------------------------------------------------------
-- ISC / Stellarium endpoints
--------------------------------------------------------------------------

function Client.base(host, port)
    return string.format("http://%s:%d", host, port)
end

-- GET 8091/new_remote_id -> id 1..9, or nil + "exceeded"/error.
function Client.new_remote_id(host, port_info, timeout)
    local body, err = Client.get(
        Client.base(host, port_info) .. "/new_remote_id",
        timeout)
    if not body then
        return nil, err
    end
    local id = tonumber((body:gsub("%s", "")))
    if not id then
        return nil, "exceeded"
    end
    return id
end

function Client.info_test(host, port_info, timeout)
    local body, err = Client.get(
        Client.base(host, port_info) .. "/", timeout)
    if not body then
        return false, err
    end
    return true
end

function Client.status(host, port_stel, timeout)
    return Client.get(
        Client.base(host, port_stel) .. "/api/main/status",
        timeout)
end

function Client.direct(host, port_stel, code, timeout)
    return Client.post_form(
        Client.base(host, port_stel) .. "/api/scripts/direct",
        { { "code", code } }, timeout)
end

-- POST /api/scripts/run for an ISC .ssc on the host
-- (exec_ssc_on_server form: id=interstellar-console/<file>).
function Client.run_script(host, port_stel, filename, timeout)
    if type(filename) ~= "string"
        or not filename:match("^[%w%._%-]+%.ssc$") then
        return nil, "invalid script name"
    end
    return Client.post_form(
        Client.base(host, port_stel) .. "/api/scripts/run",
        { { "id", "interstellar-console/" .. filename } },
        timeout)
end

function Client.state_file(host, port_info, filename, timeout)
    return Client.get(
        Client.base(host, port_info) .. "/" .. filename,
        timeout)
end

return Client
