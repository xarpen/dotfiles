local utils = require "mp.utils"
local msg = require "mp.msg"
local marks = {}

local function run(args)
    return utils.subprocess({args = args, cancellable = false, capture_stderr = true})
end

local function trash_command()
    if package.config:sub(1, 1) ~= "/" then
        return nil
    end
    local result = run({"uname", "-s"})
    if result.status ~= 0 then
        return nil
    end
    local system = result.stdout:match("^%S+")
    if system == "Linux" then
        return {"gio", "trash", "--"}
    elseif system == "Darwin" then
        for _, path in ipairs({"/usr/bin/trash", "/opt/homebrew/opt/trash/bin/trash", "/usr/local/opt/trash/bin/trash"}) do
            local info = utils.file_info(path)
            if info and info.is_file then
                return {path}
            end
        end
    end
end

local function mark_file()
    local path = mp.get_property("path")
    local cwd = mp.get_property("working-directory")
    if not path or path == "" or path == "-" or path:match("^[%w+.-]+://") or not cwd then
        mp.osd_message("Only local files can be marked")
        return
    end
    path = utils.join_path(cwd, path)
    local _, name = utils.split_path(path)
    if marks[path] then
        marks[path] = nil
        mp.osd_message("Unmarked: " .. name)
        return
    end
    local info = utils.file_info(path)
    if not info or not info.is_file then
        mp.osd_message("Not a regular file")
        return
    end
    marks[path] = info
    mp.osd_message("Marked for trash: " .. name)
end

local function show_marks()
    local names = {}
    for path in pairs(marks) do
        local _, name = utils.split_path(path)
        names[#names + 1] = name
    end
    table.sort(names)
    mp.osd_message(#names > 0 and ("Trash marks:\n" .. table.concat(names, "\n")) or "No trash marks", 4)
end

local function clear_marks()
    marks = {}
    mp.osd_message("Trash marks cleared")
end

local function trash_marked()
    if not next(marks) then
        return
    end
    local command = trash_command()
    if not command then
        msg.error("Trash command unavailable; marked files left untouched")
        return
    end
    for path, marked in pairs(marks) do
        local info = utils.file_info(path)
        if not info or not info.is_file or info.size ~= marked.size or info.mtime ~= marked.mtime or info.ctime ~= marked.ctime then
            msg.warn("Skipping changed or missing file: " .. path)
        else
            local args = {}
            for i, arg in ipairs(command) do
                args[i] = arg
            end
            args[#args + 1] = path
            local result = run(args)
            if result.status ~= 0 then
                msg.error("Could not move file to trash: " .. path .. " " .. (result.stderr or result.error or ""))
            end
        end
    end
end

mp.add_key_binding("ctrl+DEL", "delete_file", mark_file)
mp.add_key_binding("alt+DEL", "list_marks", show_marks)
mp.add_key_binding("ctrl+shift+DEL", "clear_list", clear_marks)
mp.register_event("shutdown", trash_marked)
