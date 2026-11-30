-- Based on kdialog-open-files (https://gist.github.com/ntasos/d1d846abd7d25e4e83a78d22ee067a22)
-- and mpv-open-file-dialog (https://github.com/rossy/mpv-open-file-dialog).

local utils = require "mp.utils"
local msg = require "mp.msg"
local unpack = table.unpack or unpack

local function zenity(args)
    local binary = "zenity"
    for _, path in ipairs({"/usr/bin/zenity", "/opt/homebrew/bin/zenity", "/usr/local/bin/zenity"}) do
        local info = utils.file_info(path)
        if info and info.is_file then
            binary = path
            break
        end
    end
    local result = utils.subprocess({
        args = {binary, unpack(args)},
        cancellable = false,
        capture_stderr = true,
    })
    if result.status == 0 then
        return result.stdout or ""
    elseif result.status ~= 1 then
        msg.error(result.stderr or result.error or "Zenity failed")
        mp.osd_message("Zenity unavailable or failed")
    end
end

local function current_directory()
    local cwd = mp.get_property("working-directory") or os.getenv("HOME") or "/"
    local path = mp.get_property("path")
    if path and path ~= "-" and not path:match("^[%w+.-]+://") then
        local directory = utils.split_path(utils.join_path(cwd, path))
        local info = utils.file_info(directory)
        if info and info.is_dir then
            cwd = directory
        end
    end
    return cwd:gsub("/+$", "") .. "/"
end

local function select_files()
    return zenity({
        "--file-selection",
        "--filename=" .. current_directory(),
        "--title=Select Files",
        "--multiple",
        "--separator=\n",
        "--file-filter=Multimedia Files|*.3ga *.egp *.3gpp *.3g2 *.3gp2 *.egpp2 *.m4v *.f4v *.mp2 *.mpeg *.vob *.ogv *.mov *.moov *.qtrv *.tv *.rvx *.webm *.flv *.mkv *.wmp *.wmv *.avi *.avf *.divx *.ogm *.mp4 *.aac *.ac3 *.flac *.mp2 *.mp3 *.m4a *.ogg *.oga *.ra *.rax *.webm *.ape *.mka *.m3u *.m3u8 *.vlc *.wma *.opus *.real *.pls *.tta *.wav",
    })
end

local function add_files(append)
    local selected = select_files()
    if not selected then
        return
    end
    local count = 0
    for path in selected:gmatch("[^\n]+") do
        local mode = "append"
        if count == 0 and (not append or mp.get_property_number("playlist-count", 0) == 0) then
            mode = "replace"
        end
        mp.commandv("loadfile", path, mode)
        count = count + 1
    end
    if append then
        mp.osd_message("Added " .. count .. " file(s) to playlist")
    end
end

local function open_url()
    local selected = zenity({"--entry", "--title=Open URL", "--text=Enter URL:"})
    local url = selected and selected:match("^[^\n]+")
    if url then
        mp.commandv("loadfile", url, "replace")
    end
end

local function add_subtitle()
    local selected = zenity({
        "--file-selection",
        "--filename=" .. current_directory(),
        "--title=Select Subtitle",
        "--file-filter=Subtitle Files|*.srt *.sub *.ass *.ssa *.mplsub *.txt",
    })
    local path = selected and selected:match("^[^\n]+")
    if path then
        mp.commandv("sub-add", path, "select")
    end
end

mp.register_script_message("zenity-open-files", function() add_files(false) end)
mp.add_key_binding("CTRL+o", "add-files-zenity", function() add_files(false) end)
mp.add_key_binding("CTRL+a", "append-files-zenity", function() add_files(true) end)
mp.add_key_binding("CTRL+u", "open-url-zenity", open_url)
mp.add_key_binding("CTRL+s", "add-subtitle-zenity", add_subtitle)
