-- Console logging that is also written to
--   %LOCALAPPDATA%\Larian Studios\Baldur's Gate 3\Script Extender\Act1WeatherSystem\<name>.log
-- so a test session can be read back afterwards even with Script Extender
-- logging turned off. Each game launch starts the file fresh.

local PREFIX = "[Act1WeatherSystem] "
local FOLDER = "Act1WeatherSystem/"
local MAX_FILE_LINES = 6000
local FLUSH_DELAY_MS = 1000

local loggers = {}

local function Timestamp()
    local ok, ms = pcall(function()
        return Ext.Utils.MonotonicTime()
    end)

    if ok and type(ms) == "number" then
        return string.format("%10.3f ", ms / 1000)
    end

    return ""
end

local function CreateLogger(name)
    local path = FOLDER .. name .. ".log"
    local written = 0
    local started = false
    local canAppend = Ext.IO ~= nil and type(Ext.IO.AppendFile) == "function"
    local history = {}
    local flushScheduled = false

    local function SaveAll()
        flushScheduled = false
        pcall(function()
            Ext.IO.SaveFile(path, table.concat(history, "\n") .. "\n")
        end)
    end

    local function Write(line)
        if not started then
            started = true
            history[#history + 1] = "Act 1 Weather System " .. name .. " log"
            pcall(function()
                Ext.IO.SaveFile(path, history[1] .. "\n")
            end)
        end

        history[#history + 1] = line

        if canAppend then
            local ok = pcall(function()
                Ext.IO.AppendFile(path, line .. "\n")
            end)

            if ok then
                return
            end

            canAppend = false
        end

        -- Without AppendFile the whole file is rewritten, batched once a second.
        if not flushScheduled then
            flushScheduled = true
            Ext.Timer.WaitFor(FLUSH_DELAY_MS, SaveAll)
        end
    end

    return function(message)
        local line = PREFIX .. tostring(message)
        Ext.Utils.Print(line)

        written = written + 1
        if written <= MAX_FILE_LINES then
            Write(Timestamp() .. line)
        elseif written == MAX_FILE_LINES + 1 then
            Write(Timestamp() .. PREFIX .. "Log file limit reached; further lines only go to the console.")
        end
    end
end

local M = {}

-- One logger per file name; "server" and "client" run in separate Lua states,
-- so each side keeps its own file.
function M.Get(name)
    if not loggers[name] then
        loggers[name] = CreateLogger(name)
    end

    return loggers[name]
end

return M
