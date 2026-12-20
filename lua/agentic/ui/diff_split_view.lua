local BufHelpers = require("agentic.utils.buf_helpers")
local Config = require("agentic.config")
local FileSystem = require("agentic.utils.file_system")
local Logger = require("agentic.utils.logger")
local ToolCallDiff = require("agentic.ui.tool_call_diff")

--- Handles side-by-side diff view using Neovim's native :diffthis command
--- @class agentic.ui.DiffSplitView
local M = {}

--- State for one owned split diff.
--- @class agentic.ui.DiffSplitView.State
--- @field original_winid number Window ID of original file buffer
--- @field original_bufnr number Buffer number of original file
--- @field new_winid number Window ID of scratch buffer window
--- @field new_bufnr number Buffer number of scratch buffer
--- @field file_path string Path to file being diffed
--- @field close_original_win? boolean Close an isolation split during teardown

--- Reconstruct full modified file from agent's partial diffs
--- Uses ToolCallDiff.match_or_substring_fallback for matching, which includes
--- fuzzy matching and single-line substring replacement fallback.
--- @param original_lines string[] Original file content
--- @param old_lines string[] Old text from agent diff
--- @param new_lines string[] New text from agent diff
--- @param replace_all boolean|nil If true, replace all matches; if false, replace only first match
--- @return string[]|nil modified_lines Full modified file content, or nil if failed
local function reconstruct_modified_file(
    original_lines,
    old_lines,
    new_lines,
    replace_all
)
    local blocks = ToolCallDiff.match_or_substring_fallback(
        original_lines,
        old_lines,
        new_lines
    )

    if not blocks or #blocks == 0 then
        return nil
    end

    if not replace_all then
        blocks = { blocks[1] }
    end

    local modified_lines = vim.deepcopy(original_lines)

    -- Process blocks in reverse order to maintain line indices
    for i = #blocks, 1, -1 do
        local block = blocks[i]

        -- Remove old lines
        for j = block.end_line, block.start_line, -1 do
            table.remove(modified_lines, j)
        end

        -- Insert new lines (use block.new_lines, not raw new_lines —
        -- substring fallback produces full modified lines)
        for j = #block.new_lines, 1, -1 do
            table.insert(modified_lines, block.start_line, block.new_lines[j])
        end
    end

    return modified_lines
end

--- Clean up any existing suggestion buffer for the given path to avoid E95
--- @param suggestion_name string
local function cleanup_stale_suggestion_buf(suggestion_name)
    local existing = vim.fn.bufnr(suggestion_name)
    if existing == -1 then
        return
    end

    -- Close any windows displaying the stale buffer
    for _, winid in ipairs(vim.fn.win_findbuf(existing)) do
        if BufHelpers.is_win_usable(winid) then
            pcall(vim.api.nvim_win_close, winid, true)
        end
    end

    pcall(vim.api.nvim_buf_delete, existing, { force = true })
end

--- Open split diff view with original and modified content
--- @param abs_path string
--- @param bufnr number
--- @param target_winid number
--- @param modified_lines string[]
--- @param diff_state agentic.ui.DiffState
--- @return boolean success
local function open_split_view(
    abs_path,
    bufnr,
    target_winid,
    modified_lines,
    diff_state,
    close_original_win
)
    local existing_split = diff_state.split_state
        and diff_state.split_state[abs_path]
    local is_new_owner = existing_split == nil
    local should_close_original_win = close_original_win
        or (existing_split and existing_split.close_original_win)
    local identity = tostring(diff_state):gsub("^table: ", "")
    local suggestion_name =
        string.format("%s (suggestion %s)", abs_path, identity)
    cleanup_stale_suggestion_buf(suggestion_name)

    local scratch_bufnr = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_name(scratch_bufnr, suggestion_name)
    vim.api.nvim_buf_set_lines(scratch_bufnr, 0, -1, false, modified_lines)

    local ft = vim.bo[bufnr].filetype
    if ft and ft ~= "" then
        vim.bo[scratch_bufnr].filetype = ft
    end

    local new_winid = vim.api.nvim_open_win(scratch_bufnr, false, {
        split = "right",
        win = target_winid,
    })

    local ok_target, err_target = pcall(
        vim.api.nvim_win_call,
        target_winid,
        function()
            vim.cmd("diffthis")
        end
    )
    local ok_new, err_new
    if ok_target then
        ok_new, err_new = pcall(vim.api.nvim_win_call, new_winid, function()
            vim.cmd("diffthis")
        end)
    end

    if not ok_target or not ok_new then
        if ok_target then
            pcall(vim.api.nvim_win_call, target_winid, function()
                vim.cmd("diffoff")
            end)
        end
        if ok_new then
            pcall(vim.api.nvim_win_call, new_winid, function()
                vim.cmd("diffoff")
            end)
        end
        if BufHelpers.is_win_usable(new_winid) then
            pcall(vim.api.nvim_win_close, new_winid, true)
        end
        if vim.api.nvim_buf_is_valid(scratch_bufnr) then
            pcall(vim.api.nvim_buf_delete, scratch_bufnr, { force = true })
        end
        Logger.notify(
            "Failed to open split diff view: "
                .. tostring(err_target or err_new)
        )
        return false
    end

    if vim.b[bufnr]._agentic_prev_modifiable == nil then
        vim.b[bufnr]._agentic_prev_modifiable = vim.bo[bufnr].modifiable
    end
    if vim.b[bufnr]._agentic_prev_modified == nil then
        vim.b[bufnr]._agentic_prev_modified = vim.bo[bufnr].modified
    end
    if is_new_owner then
        local owner_count = vim.b[bufnr]._agentic_diff_split_owner_count or 0
        vim.b[bufnr]._agentic_diff_split_owner_count = owner_count + 1
    end
    vim.bo[bufnr].modifiable = false
    vim.bo[bufnr].modified = true

    vim.bo[scratch_bufnr].modifiable = false

    vim.schedule(function()
        local current_split = diff_state.split_state
            and diff_state.split_state[abs_path]
        if not current_split then
            return
        end
        local current_winid = current_split.original_winid
        if
            not BufHelpers.is_win_usable(current_winid)
            or vim.api.nvim_win_get_buf(current_winid)
                ~= current_split.original_bufnr
        then
            return
        end
        local center_cmd = Config.diff_preview.center_on_navigate_hunks and "zz"
            or ""
        pcall(vim.api.nvim_win_call, current_winid, function()
            vim.cmd("normal! gg]c" .. center_cmd)
        end)
    end)

    diff_state.split_state = diff_state.split_state or {}
    diff_state.split_state[abs_path] = {
        original_winid = target_winid,
        original_bufnr = bufnr,
        new_winid = new_winid,
        new_bufnr = scratch_bufnr,
        file_path = abs_path,
        close_original_win = should_close_original_win,
    }

    return true
end

--- Resolve buffer and target window for a file path.
--- get_winid is called when the buffer is not already visible in any window.
--- It must return a window that is displaying bufnr (i.e. call
--- nvim_win_set_buf before returning), as open_split_view runs :diffthis
--- on the returned window. See session_manager.lua get_winid for reference.
--- @param abs_path string
--- @param get_winid fun(bufnr: number): number|nil
--- @param tabpage integer|nil
--- @param diff_state agentic.ui.DiffState
--- @return number|nil bufnr
--- @return number|nil target_winid
--- @return boolean|nil close_original_win
local function resolve_buf_and_win(abs_path, get_winid, tabpage, diff_state)
    local bufnr = vim.fn.bufnr(abs_path)
    if bufnr == -1 then
        bufnr = vim.fn.bufadd(abs_path)
    end

    local existing_split = diff_state.split_state
        and diff_state.split_state[abs_path]
    if
        existing_split
        and BufHelpers.is_win_usable(existing_split.original_winid)
        and vim.api.nvim_win_get_buf(existing_split.original_winid) == bufnr
    then
        return bufnr,
            existing_split.original_winid,
            existing_split.close_original_win
    end

    local winid = BufHelpers.find_visible_win(bufnr, nil, tabpage)
    local target_winid = winid or get_winid(bufnr)
    if not target_winid then
        Logger.debug("show_split_diff: no valid window found")
        return nil, nil, nil
    end

    local claimed_bufnr
    for path, split_state in pairs(diff_state.split_state or {}) do
        if path ~= abs_path then
            if split_state.original_winid == target_winid then
                claimed_bufnr = split_state.original_bufnr
                break
            end
            if split_state.new_winid == target_winid then
                claimed_bufnr = split_state.new_bufnr
                break
            end
        end
    end

    if claimed_bufnr then
        if
            not BufHelpers.is_win_usable(target_winid)
            or not vim.api.nvim_buf_is_valid(claimed_bufnr)
        then
            return nil, nil, nil
        end
        local restored =
            pcall(vim.api.nvim_win_set_buf, target_winid, claimed_bufnr)
        if not restored then
            return nil, nil, nil
        end
        local opened, isolated_winid =
            pcall(vim.api.nvim_open_win, bufnr, false, {
                split = "right",
                win = target_winid,
            })
        if not opened then
            return nil, nil, nil
        end
        return bufnr, isolated_winid, true
    end

    -- Ensure the target window actually displays the buffer (get_winid
    -- callbacks may return a window without loading the buffer into it)
    if vim.api.nvim_win_get_buf(target_winid) ~= bufnr then
        local ok, err = pcall(vim.api.nvim_win_set_buf, target_winid, bufnr)
        if not ok then
            Logger.debug("resolve_buf_and_win: failed to set buffer:", err)
            return nil, nil, nil
        end
    end

    local owner_count = vim.b[bufnr]._agentic_diff_split_owner_count or 0
    if owner_count > 0 then
        local opened, isolated_winid =
            pcall(vim.api.nvim_open_win, bufnr, false, {
                split = "right",
                win = target_winid,
            })
        if not opened then
            return nil, nil, nil
        end
        return bufnr, isolated_winid, true
    end

    return bufnr, target_winid, false
end

--- Reuse an already-open split for this path, updating its scratch lines.
--- @param abs_path string
--- @param modified_lines string[]
--- @param diff_state agentic.ui.DiffState
--- @return boolean reused
local function update_existing_split(abs_path, modified_lines, diff_state)
    local existing_split = diff_state.split_state
        and diff_state.split_state[abs_path]
    if
        not existing_split
        or not vim.api.nvim_buf_is_valid(existing_split.new_bufnr)
    then
        return false
    end
    local scratch_bufnr = existing_split.new_bufnr
    vim.bo[scratch_bufnr].modifiable = true
    vim.api.nvim_buf_set_lines(scratch_bufnr, 0, -1, false, modified_lines)
    vim.bo[scratch_bufnr].modifiable = false
    return true
end

--- @param abs_path string
--- @param diff_state agentic.ui.DiffState
--- @return string[]|nil lines
local function split_source_lines(abs_path, diff_state)
    local existing_split = diff_state.split_state
        and diff_state.split_state[abs_path]
    if
        existing_split
        and vim.api.nvim_buf_is_valid(existing_split.new_bufnr)
    then
        return vim.api.nvim_buf_get_lines(
            existing_split.new_bufnr,
            0,
            -1,
            false
        )
    end
    return FileSystem.read_from_buffer_or_disk(abs_path)
end

--- @param opts agentic.ui.DiffPreview.ShowOpts
function M.show_split_diff(opts)
    if not opts.state then
        return false
    end
    local old_lines = ToolCallDiff.normalize_to_lines(opts.diff.old)
    local new_lines = ToolCallDiff.normalize_to_lines(opts.diff.new)

    local abs_path = FileSystem.to_absolute_path(opts.file_path)

    local existing_bufnr = vim.fn.bufnr(abs_path)
    if
        existing_bufnr ~= -1
        and vim.b[existing_bufnr]._agentic_inline_diff_owner
    then
        Logger.debug("show_split_diff: buffer already has an inline preview")
        return false
    end

    -- Nothing to diff (e.g. Write tool initial call with empty content)
    if
        ToolCallDiff.is_empty_lines(old_lines)
        and ToolCallDiff.is_empty_lines(new_lines)
    then
        return false
    end

    -- Full file replacement (Write tool): old_lines is empty but file may exist on disk
    if ToolCallDiff.is_empty_lines(old_lines) then
        local bufnr_check = vim.fn.bufnr(abs_path)
        local file_exists = (
            bufnr_check ~= -1 and vim.api.nvim_buf_is_loaded(bufnr_check)
        ) or vim.uv.fs_stat(abs_path) ~= nil
        if not file_exists then
            -- Truly new file, fallback to inline mode
            Logger.debug("show_split_diff: new file, fallback to inline mode")
            return false
        end

        if
            opts.keep_existing
            and update_existing_split(abs_path, new_lines, opts.state)
        then
            return true
        end

        local bufnr, target_winid, close_original_win = resolve_buf_and_win(
            abs_path,
            opts.get_winid,
            opts.tabpage,
            opts.state
        )
        if not bufnr or not target_winid then
            return false
        end

        return open_split_view(
            abs_path,
            bufnr,
            target_winid,
            new_lines,
            opts.state,
            close_original_win
        )
    end

    local source_lines
    if opts.keep_existing then
        source_lines = split_source_lines(abs_path, opts.state)
    else
        source_lines = FileSystem.read_from_buffer_or_disk(abs_path)
    end
    if not source_lines then
        Logger.notify("Failed to read file: " .. abs_path)
        return false
    end

    local modified_lines = reconstruct_modified_file(
        source_lines,
        old_lines,
        new_lines,
        opts.diff.all
    )
    if not modified_lines then
        Logger.notify(
            "show_split_diff: could not match diff in file, the agent will most likely fail and retry"
        )
        return false
    end

    if
        opts.keep_existing
        and update_existing_split(abs_path, modified_lines, opts.state)
    then
        return true
    end

    local bufnr, target_winid, close_original_win =
        resolve_buf_and_win(abs_path, opts.get_winid, opts.tabpage, opts.state)
    if not bufnr or not target_winid then
        return false
    end

    return open_split_view(
        abs_path,
        bufnr,
        target_winid,
        modified_lines,
        opts.state,
        close_original_win
    )
end

--- @param diff_state agentic.ui.DiffState
--- @return agentic.ui.DiffSplitView.State|nil state
function M.find_split_state(diff_state)
    local split_states = diff_state.split_state
    if not split_states then
        return nil
    end
    local current_bufnr = vim.api.nvim_get_current_buf()
    --- @type agentic.ui.DiffSplitView.State|nil
    local fallback
    for _, state in pairs(split_states) do
        if
            state.original_bufnr == current_bufnr
            or state.new_bufnr == current_bufnr
        then
            return state
        end
        fallback = fallback or state
    end
    return fallback
end

--- @param state agentic.ui.DiffSplitView.State
local function teardown_split(state)
    if not state then
        return
    end

    local original_owned = BufHelpers.is_win_usable(state.original_winid)
        and vim.api.nvim_win_get_buf(state.original_winid)
            == state.original_bufnr
    if original_owned then
        vim.api.nvim_win_call(state.original_winid, function()
            vim.cmd("diffoff")
        end)
    end

    local new_owned = BufHelpers.is_win_usable(state.new_winid)
        and vim.api.nvim_win_get_buf(state.new_winid) == state.new_bufnr
    if new_owned then
        vim.api.nvim_win_call(state.new_winid, function()
            vim.cmd("diffoff")
        end)
        if
            BufHelpers.is_win_usable(state.new_winid)
            and vim.api.nvim_win_get_buf(state.new_winid) == state.new_bufnr
        then
            pcall(vim.api.nvim_win_close, state.new_winid, true)
        end
    end

    if
        state.close_original_win
        and BufHelpers.is_win_usable(state.original_winid)
        and vim.api.nvim_win_get_buf(state.original_winid)
            == state.original_bufnr
    then
        pcall(vim.api.nvim_win_close, state.original_winid, true)
    end

    if vim.api.nvim_buf_is_valid(state.new_bufnr) then
        pcall(vim.api.nvim_buf_delete, state.new_bufnr, { force = true })
    end

    if vim.api.nvim_buf_is_valid(state.original_bufnr) then
        local owner_count =
            vim.b[state.original_bufnr]._agentic_diff_split_owner_count
        if owner_count and owner_count > 1 then
            vim.b[state.original_bufnr]._agentic_diff_split_owner_count = owner_count
                - 1
            return
        end
        vim.b[state.original_bufnr]._agentic_diff_split_owner_count = nil
        local prev_modifiable =
            vim.b[state.original_bufnr]._agentic_prev_modifiable
        local prev_modified = vim.b[state.original_bufnr]._agentic_prev_modified

        if prev_modifiable ~= nil then
            vim.bo[state.original_bufnr].modifiable = prev_modifiable
            vim.b[state.original_bufnr]._agentic_prev_modifiable = nil
        end

        if prev_modified ~= nil then
            vim.bo[state.original_bufnr].modified = prev_modified
            vim.b[state.original_bufnr]._agentic_prev_modified = nil
        end
    end
end

--- @param diff_state agentic.ui.DiffState
--- @param file_path string|nil
--- @return boolean cleared
function M.clear_split_diff(diff_state, file_path)
    local split_states = diff_state.split_state
    if not split_states then
        return false
    end
    local cleared = false
    if file_path then
        local abs_path = FileSystem.to_absolute_path(file_path)
        local state = split_states[abs_path]
        if state then
            teardown_split(state)
            split_states[abs_path] = nil
            cleared = true
        end
    else
        for path, state in pairs(split_states) do
            teardown_split(state)
            split_states[path] = nil
            cleared = true
        end
    end
    if next(split_states) == nil then
        diff_state.split_state = nil
    end
    return cleared
end

return M
