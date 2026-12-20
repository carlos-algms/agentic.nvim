local Config = require("agentic.config")
local DiffPreview = require("agentic.ui.diff_preview")
local Logger = require("agentic.utils.logger")
local ToolCallDiff = require("agentic.ui.tool_call_diff")

--- Mutated in place by the stateless `DiffPreview` / `DiffSplitView` /
--- `HunkNavigation` modules, which receive it as an argument.
--- @class agentic.ui.DiffState
--- @field preview_bufnr? integer
--- @field preview_winid? integer Window the diff was painted in
--- @field preview_tool_call_id? string Tool call owning the inline preview
--- @field preview_lines? string[] Virtual content after composed inline diffs
--- @field preview_path? string Absolute path for the active inline preview
--- @field preview_incomplete? boolean True when an inline append could not be composed; earlier preview stays
--- @field split_state? table<string, agentic.ui.DiffSplitView.State>

--- Coordinates edit-diff previews for one session.
--- @class agentic.ui.DiffCoordinator
--- @field _widget agentic.ui.ChatWidget
--- @field _message_writer agentic.ui.MessageWriter
--- @field _displayed_paths table<string, string> Path shown for each tool call
--- @field _accepted_paths table<string, string[]> Accepted preview paths for completion cleanup
--- @field diff_state agentic.ui.DiffState
local DiffCoordinator = {}
DiffCoordinator.__index = DiffCoordinator

--- @param widget agentic.ui.ChatWidget
--- @param message_writer agentic.ui.MessageWriter
--- @return agentic.ui.DiffCoordinator
function DiffCoordinator:new(widget, message_writer)
    --- @type agentic.ui.DiffState
    local diff_state = {}

    local instance = setmetatable({
        _widget = widget,
        _message_writer = message_writer,
        _displayed_paths = {},
        _accepted_paths = {},
        diff_state = diff_state,
    }, self)

    DiffPreview.setup_diff_navigation_keymaps(widget.buf_nrs, diff_state)
    return instance
end

--- @param tool_call_id string|nil
--- @return agentic.ui.MessageWriter.ToolCallBlock|nil tracker
function DiffCoordinator:_edit_tracker(tool_call_id)
    local tracker = tool_call_id
        and self._message_writer.tool_call_blocks[tool_call_id]

    if
        not tracker
        or tracker.kind ~= "edit"
        or not ToolCallDiff.has_diff(tracker)
    then
        return nil
    end

    return tracker
end

--- @param tool_call_id string
function DiffCoordinator:show(tool_call_id)
    local tabpage = self._widget:get_visible_tab_id()
    if not Config.diff_preview.enabled or not tabpage then
        return
    end

    local tracker = self:_edit_tracker(tool_call_id)
    if not tracker then
        return
    end

    local preview_tracker = {
        tool_call_id = tracker.tool_call_id,
        diffs = tracker.latest_diffs or tracker.diffs,
        file_path = tracker.latest_file_path or tracker.file_path,
        file_paths = tracker.file_paths,
    }
    local file_path, diffs = ToolCallDiff.first_path_group(preview_tracker)
    if not file_path then
        return
    end

    local function get_winid(bufnr)
        local winid = self._widget:find_first_non_widget_window()
        if not winid then
            return self._widget:open_editor_window(bufnr)
        end
        local set_ok, set_err = pcall(vim.api.nvim_win_set_buf, winid, bufnr)

        if not set_ok then
            Logger.notify(
                "Failed to set buffer in window: " .. tostring(set_err),
                vim.log.levels.WARN
            )
            return nil
        end
        return winid
    end

    local last_action = nil
    for index, diff in ipairs(diffs) do
        local ok, shown, retired, incomplete, noop =
            pcall(DiffPreview.show_diff, {
                file_path = file_path,
                diff = diff,
                state = self.diff_state,
                tabpage = tabpage,
                get_winid = get_winid,
                append = index > 1,
                tool_call_id = tool_call_id,
            })
        if not ok then
            Logger.notify(
                "Failed to show diff preview: " .. tostring(shown),
                vim.log.levels.WARN
            )
            break
        elseif retired then
            last_action = "retired"
        elseif incomplete then
            last_action = "incomplete"
            break
        elseif shown then
            last_action = "shown"
        elseif noop then
            -- Harmless empty hunk: keep the sequence going.
        else
            break
        end
    end
    if last_action == "shown" or last_action == "incomplete" then
        self._displayed_paths[tool_call_id] = file_path
    elseif last_action == "retired" then
        self._displayed_paths[tool_call_id] = nil
    end
end

--- @param tool_call_id string
--- @return string|nil path
function DiffCoordinator:get_displayed_path(tool_call_id)
    return self._displayed_paths[tool_call_id]
end

--- @param tool_call_id string
--- @return string[] paths
function DiffCoordinator:get_accepted_paths(tool_call_id)
    local accepted = self._accepted_paths[tool_call_id]
    if not accepted then
        return {}
    end
    local paths = {}
    for i, path in ipairs(accepted) do
        paths[i] = path
    end
    return paths
end

--- @param tool_call_id string
function DiffCoordinator:forget_accepted_paths(tool_call_id)
    self._accepted_paths[tool_call_id] = nil
end

--- @param tool_call_id string
--- @param is_rejection boolean|nil
function DiffCoordinator:clear(tool_call_id, is_rejection)
    local tracker = self:_edit_tracker(tool_call_id)
    if not tracker then
        return
    end

    local displayed = self._displayed_paths[tool_call_id]
    if not is_rejection and displayed then
        local accepted = self._accepted_paths[tool_call_id]
        if not accepted then
            accepted = {}
            self._accepted_paths[tool_call_id] = accepted
        end
        if not vim.tbl_contains(accepted, displayed) then
            accepted[#accepted + 1] = displayed
        end
    end
    --- @type string|nil
    local file_path = displayed
    if not file_path then
        local accepted = self._accepted_paths[tool_call_id]
        file_path = accepted and accepted[#accepted] or nil
    end
    if not file_path then
        local diff = tracker.diffs[1]
        file_path = ToolCallDiff.resolve_path(diff, tracker)
    end
    self._displayed_paths[tool_call_id] = nil
    if file_path then
        DiffPreview.clear_diff(
            file_path,
            is_rejection,
            self.diff_state,
            tool_call_id
        )
    end
end

return DiffCoordinator
