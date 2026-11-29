local obs = obslua

-- OBS only looks up the running applications when a macOS audio capture
-- source is created or its properties are opened. An application started
-- after OBS therefore stays silent until OBS restarts. This script watches
-- the applications that "Application Audio Capture" sources point to and
-- reconnects those sources when their application starts.

local SOURCE_ID = "sck_audio_capture"
local APPLICATION_CAPTURE = 1
local POLL_MS = 2000

local temp_dir = (os.getenv("TMPDIR") or "/tmp"):gsub("/+$", "")
local status_path = string.format("%s/obs-app-audio-reconnect-%d.txt", temp_dir, os.time())

local running = {}
local pending = {}

local function log(message)
    obs.script_log(obs.LOG_INFO, message)
end

local function application_sources()
    local result = {}
    local sources = obs.obs_enum_sources()
    if not sources then
        return result
    end

    for _, source in ipairs(sources) do
        if obs.obs_source_get_unversioned_id(source) == SOURCE_ID then
            local settings = obs.obs_source_get_settings(source)
            local application = obs.obs_data_get_string(settings, "application")
            local capture_type = obs.obs_data_get_int(settings, "type")
            obs.obs_data_release(settings)

            if capture_type == APPLICATION_CAPTURE and application:match("^[%w%.%-]+$") then
                result[application] = result[application] or {}
                table.insert(result[application], obs.obs_source_get_name(source))
            end
        end
    end

    obs.source_list_release(sources)
    return result
end

local function check_command(applications)
    local checks = {}
    for application in pairs(applications) do
        table.insert(checks, string.format(
            'if [ -n "$(/usr/bin/lsappinfo find bundleid=%s)" ]; then echo "%s 1"; else echo "%s 0"; fi',
            application, application, application))
    end
    if #checks == 0 then
        return nil
    end
    return "( " .. table.concat(checks, "; ") .. " )"
end

local function parse_status(lines)
    local status = {}
    for line in lines do
        local application, flag = line:match("^(%S+) ([01])$")
        if application then
            status[application] = flag == "1"
        end
    end
    return status
end

-- Runs in the background so the OBS render thread never waits for it.
local function start_check(applications)
    local command = check_command(applications)
    if not command then
        return
    end
    local temporary_path = status_path .. ".tmp"
    os.execute(string.format("%s > '%s' 2>/dev/null && mv '%s' '%s' &",
        command, temporary_path, temporary_path, status_path))
end

local function read_check()
    local file = io.open(status_path, "r")
    if not file then
        return nil
    end
    local status = parse_status(file:lines())
    file:close()
    os.remove(status_path)
    return status
end

local function reconnect(name)
    local source = obs.obs_get_source_by_name(name)
    if not source then
        return
    end

    -- Opening the properties makes the source fetch a fresh application list.
    local properties = obs.obs_source_properties(source)
    if properties then
        obs.obs_properties_destroy(properties)
    end

    -- Updating with unchanged settings restarts the capture with that list.
    local settings = obs.obs_source_get_settings(source)
    obs.obs_source_update(source, settings)
    obs.obs_data_release(settings)
    obs.obs_source_release(source)

    log(string.format("Quelle „%s“ neu verbunden.", name))
end

local function poll()
    local applications = application_sources()

    for application in pairs(pending) do
        pending[application] = nil
        for _, name in ipairs(applications[application] or {}) do
            reconnect(name)
        end
    end

    local status = read_check()
    if status then
        for application, is_running in pairs(status) do
            if is_running and running[application] == false then
                -- Give the application one poll interval to open its window.
                pending[application] = true
                log(string.format("%s wurde gestartet.", application))
            end
            running[application] = is_running
        end
    end

    start_check(applications)
end

local function initial_check()
    local command = check_command(application_sources())
    if not command then
        return
    end
    local pipe = io.popen(command)
    if not pipe then
        return
    end
    for application, is_running in pairs(parse_status(pipe:lines())) do
        running[application] = is_running
    end
    pipe:close()
end

function script_description()
    return "Verbindet macOS-Anwendungsaudioaufnahmen neu, sobald ihre App startet. "
        .. "So spielt es keine Rolle mehr, ob Jingles, Chrome oder eine andere App vor oder nach OBS geöffnet wird."
end

function script_load()
    initial_check()
    obs.timer_add(poll, POLL_MS)
end

function script_unload()
    obs.timer_remove(poll)
    os.remove(status_path)
    os.remove(status_path .. ".tmp")
end
