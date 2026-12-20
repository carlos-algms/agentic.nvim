local Config = require("agentic.config")
local DiffPreview = require("agentic.ui.diff_preview")
local DiffStateIndex = require("agentic.ui.diff_state")
local Logger = require("agentic.utils.logger")
local ToolCallDiff = require("agentic.ui.tool_call_diff")

--- Mutated in place by the stateless `DiffPreview` / `DiffSplitView` /
--- `HunkNavigation` modules, which receive it as an argument.
--- @class agentic.ui.DiffState
--- @field preview_bufnr? integer Most recently tracked preview buffer for this session
--- @field preview_winid? integer Window where preview_bufnr was painted
--- @field preview_bufnrs? table<integer, integer> Active preview buffers for this session, bufnr -> winid
--- @field split_state? table<string, agentic.ui.DiffSplitView.State>

--- Coordinates edit-diff previews for one session.
--- @class agentic.ui.DiffCoordinator
--- @field _widget agentic.ui.ChatWidget
--- @field _message_writer agentic.ui.MessageWriter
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

--- @param tracker agentic.ui.MessageWriter.ToolCallBlock
--- @param diff agentic.ui.MessageWriter.ToolCallDiff
--- @return string|nil file_path
function DiffCoordinator:_diff_path(tracker, diff)
    return ToolCallDiff.resolve_path(diff, tracker)
end

--- @param winid integer
--- @return boolean available
function DiffCoordinator:_is_winid_available(winid)
    local bufnr = vim.api.nvim_win_get_buf(winid)
    if DiffStateIndex.is_tracked(self.diff_state, bufnr) then
        return false
    end
    local split_states = self.diff_state.split_state
    if split_states then
        for _, split_state in pairs(split_states) do
            if
                split_state.original_winid == winid
                or split_state.new_winid == winid
            then
                return false
            end
        end
    end
    return true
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

    local function get_winid(bufnr)
        local winid = self._widget:find_first_non_widget_window(
            tabpage,
            function(candidate_winid)
                return self:_is_winid_available(candidate_winid)
            end
        )
        if not winid then
            return self._widget:open_editor_window(bufnr)
        end
        local ok, err = pcall(vim.api.nvim_win_set_buf, winid, bufnr)

        if not ok then
            Logger.notify(
                "Failed to set buffer in window: " .. tostring(err),
                vim.log.levels.WARN
            )
            return nil
        end
        return winid
    end

    local retired_previous = false
    local shown_paths = {}
    for _, diff in ipairs(tracker.diffs) do
        local file_path = self:_diff_path(tracker, diff)
        if file_path then
            local opts = {
                file_path = file_path,
                diff = diff,
                state = self.diff_state,
                tabpage = tabpage,
                get_winid = get_winid,
                retire_existing = not retired_previous,
                keep_existing = shown_paths[file_path] == true,
            }
            local ok, shown, retired = pcall(DiffPreview.show_diff, opts)
            if not ok then
                Logger.notify(
                    "Failed to show diff preview: " .. tostring(shown),
                    vim.log.levels.WARN
                )
                shown = false
                retired = false
            end
            if shown then
                shown_paths[file_path] = true
                if retired then
                    retired_previous = true
                end
            end
        end
    end
end

--- @param tool_call_id string
--- @param is_rejection boolean|nil
function DiffCoordinator:clear(tool_call_id, is_rejection)
    local tracker = self:_edit_tracker(tool_call_id)
    if not tracker then
        return
    end

    local paths = ToolCallDiff.resolve_paths(tracker)
    for _, file_path in ipairs(paths) do
        DiffPreview.clear_diff(file_path, is_rejection, self.diff_state)
    end
end

return DiffCoordinator
