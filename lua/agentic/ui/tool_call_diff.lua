--- @class agentic.ui.ToolCallDiff.DiffBlock
--- @field start_line integer
--- @field end_line integer
--- @field old_lines string[]
--- @field new_lines string[]

--- @class agentic.ui.ToolCallDiff.ChangedPair
--- @field old_idx integer|nil Original index in old_lines (nil if pure insertion)
--- @field new_idx integer|nil Original index in new_lines (nil if pure deletion)
--- @field old_line string|nil Old line content
--- @field new_line string|nil New line content

--- @class agentic.ui.ToolCallDiff.FilteredLines
--- @field old_lines string[] Filtered old lines (only changed)
--- @field new_lines string[] Filtered new lines (only changed)
--- @field pairs agentic.ui.ToolCallDiff.ChangedPair[] Paired changed lines with indices

--- @class agentic.ui.ToolCallDiff.ExtractOpts
--- @field path string
--- @field new_text string[]
--- @field old_text? string[]
--- @field replace_all? boolean
--- @field normalized? boolean Inputs are already normalized line arrays
--- @field strict? boolean When true, don't return fallback blocks if match fails

--- @class agentic.ui.ToolCallDiff.PathGroup
--- @field path string First resolved path in the group
--- @field key string Absolute path used for matching
--- @field diffs agentic.ui.MessageWriter.ToolCallDiff[]

--- @alias agentic.ui.ToolCallDiff.TrackerSource {
---   tool_call_id?: string,
---   diffs?: agentic.ui.MessageWriter.ToolCallDiff[],
---   file_path?: string,
---   file_paths?: string[],
---   raw_file_path?: string,
---   latest_diffs?: agentic.ui.MessageWriter.ToolCallDiff[],
---   latest_file_path?: string,
---   latest_paths?: string[],
--- }

--- @class agentic.ui.ToolCallDiff
local M = {}

local TextMatcher = require("agentic.utils.text_matcher")
local FileSystem = require("agentic.utils.file_system")
local Logger = require("agentic.utils.logger")

-- vim.diff was renamed to vim.text.diff (identical signature, just namespace move)
-- Fallback needed for backward compatibility with Neovim < 0.12
--- @type fun(a: string, b: string, opts: table): integer[][]
--- @diagnostic disable-next-line: deprecated
local diff_fn = vim.text and vim.text.diff or vim.diff

--- @param lines string[]
--- @return boolean is_empty
function M.is_empty_lines(lines)
    return #lines == 0 or (#lines == 1 and lines[1] == "")
end

--- @param opts agentic.ui.ToolCallDiff.ExtractOpts
--- @return agentic.ui.ToolCallDiff.DiffBlock[] diff_blocks
function M.extract_diff_blocks(opts)
    --- @type agentic.ui.ToolCallDiff.DiffBlock[]
    local diff_blocks = {}

    if not opts.path or opts.path == "" or not opts.new_text then
        return diff_blocks
    end

    --- @type string[]
    local old_lines
    --- @type string[]
    local new_lines
    if opts.normalized then
        old_lines = opts.old_text ~= nil
                and opts.old_text ~= vim.NIL
                and opts.old_text
            or {}
        new_lines = opts.new_text ~= nil
                and opts.new_text ~= vim.NIL
                and opts.new_text
            or {}
    else
        old_lines = M.normalize_to_lines(opts.old_text)
        new_lines = M.normalize_to_lines(opts.new_text)
    end

    local abs_path = FileSystem.to_absolute_path(opts.path)
    local file_lines = FileSystem.read_from_buffer_or_disk(abs_path) or {}

    -- When old_text is nil/empty but file exists, treat as full file replacement
    if M.is_empty_lines(old_lines) and #file_lines > 0 then
        old_lines = file_lines
    end

    if M.is_empty_lines(old_lines) then
        -- Both empty: nothing to diff (e.g. Write tool initial call with empty content)
        if not M.is_empty_lines(new_lines) then
            table.insert(diff_blocks, M._create_new_file_diff_block(new_lines))
        end
    else
        local blocks =
            M.match_or_substring_fallback(file_lines, old_lines, new_lines)

        if blocks then
            if opts.replace_all then
                vim.list_extend(diff_blocks, blocks)
            else
                -- Only use the first match if replace_all is false
                table.insert(diff_blocks, blocks[1])
            end
        elseif not opts.strict then
            Logger.debug("[ACP diff] Failed to locate diff", opts.path)
            -- Fallback: display the diff even if we can't match it
            table.insert(diff_blocks, {
                start_line = 1,
                end_line = math.max(1, #old_lines),
                old_lines = old_lines,
                new_lines = new_lines,
            })
        end
    end

    return M.minimize_diff_blocks(diff_blocks)
end

--- Convert a hunk to a minimized diff block
--- @param diff_block agentic.ui.ToolCallDiff.DiffBlock
--- @param hunk integer[]
--- @return agentic.ui.ToolCallDiff.DiffBlock
local function hunk_to_block(diff_block, hunk)
    local start_a, count_a, start_b, count_b = unpack(hunk)

    --- @type number|nil
    local start_line
    --- @type number|nil
    local end_line
    --- @type string[]|nil
    local old_lines
    --- @type string[]|nil
    local new_lines

    if count_a > 0 then
        local end_a = math.min(start_a + count_a - 1, #diff_block.old_lines)
        old_lines = vim.list_slice(diff_block.old_lines, start_a, end_a)
        start_line = diff_block.start_line + start_a - 1
        end_line = start_line + count_a - 1
    else
        -- Pure insertion: position before which to insert
        old_lines = {}
        start_line = diff_block.start_line + start_a
        end_line = start_line - 1
    end

    if count_b > 0 then
        local end_b = math.min(start_b + count_b - 1, #diff_block.new_lines)
        new_lines = vim.list_slice(diff_block.new_lines, start_b, end_b)
    else
        new_lines = {}
    end

    --- @type agentic.ui.ToolCallDiff.DiffBlock
    local result = {
        start_line = start_line,
        end_line = end_line,
        old_lines = old_lines,
        new_lines = new_lines,
    }

    return result
end

--- Represent a line array so vim.diff preserves trailing blank lines.
--- @param lines string[]
--- @return string
local function lines_to_diff_string(lines)
    if #lines == 0 then
        return ""
    end
    local text = table.concat(lines, "\n")
    if lines[#lines] == "" then
        text = text .. "\n"
    end
    return text
end

--- Minimize diff blocks by removing unchanged lines using vim.diff
--- @param diff_blocks agentic.ui.ToolCallDiff.DiffBlock[]
--- @return agentic.ui.ToolCallDiff.DiffBlock[]
function M.minimize_diff_blocks(diff_blocks)
    --- @type agentic.ui.ToolCallDiff.DiffBlock[]
    local minimized = {}

    for _, diff_block in ipairs(diff_blocks) do
        local old_string = lines_to_diff_string(diff_block.old_lines)
        local new_string = lines_to_diff_string(diff_block.new_lines)

        -- Skip unchanged blocks
        if old_string ~= new_string then
            if #diff_block.old_lines == 1 and #diff_block.new_lines == 1 then
                -- Fast path for single-line blocks
                table.insert(minimized, diff_block)
            else
                local patch = diff_fn(old_string, new_string, {
                    algorithm = "histogram",
                    result_type = "indices",
                    ctxlen = 0,
                })

                if #patch > 0 then
                    for _, hunk in ipairs(patch) do
                        table.insert(minimized, hunk_to_block(diff_block, hunk))
                    end
                else
                    -- Edge case: vim.diff returns empty patch but strings differ
                    table.insert(minimized, diff_block)
                end
            end
        end
    end

    table.sort(minimized, function(a, b)
        return a.start_line < b.start_line
    end)

    return minimized
end

--- Create a diff block for a new file
--- @param new_lines string[]
--- @return agentic.ui.ToolCallDiff.DiffBlock
function M._create_new_file_diff_block(new_lines)
    return {
        start_line = 1,
        end_line = math.max(1, #new_lines),
        old_lines = {},
        new_lines = new_lines,
    }
end

--- Add a deletion pair to the result
--- @param result agentic.ui.ToolCallDiff.FilteredLines
--- @param old_idx integer
--- @param old_line string
local function add_deletion(result, old_idx, old_line)
    table.insert(result.old_lines, old_line)
    table.insert(result.pairs, {
        old_idx = old_idx,
        new_idx = nil,
        old_line = old_line,
        new_line = nil,
    })
end

--- Add an insertion pair to the result
--- @param result agentic.ui.ToolCallDiff.FilteredLines
--- @param new_idx integer
--- @param new_line string
local function add_insertion(result, new_idx, new_line)
    table.insert(result.new_lines, new_line)
    table.insert(result.pairs, {
        old_idx = nil,
        new_idx = new_idx,
        old_line = nil,
        new_line = new_line,
    })
end

--- Add a modification pair to the result
--- @param result agentic.ui.ToolCallDiff.FilteredLines
--- @param old_idx integer
--- @param new_idx integer
--- @param old_line string
--- @param new_line string
local function add_modification(result, old_idx, new_idx, old_line, new_line)
    table.insert(result.old_lines, old_line)
    table.insert(result.new_lines, new_line)
    table.insert(result.pairs, {
        old_idx = old_idx,
        new_idx = new_idx,
        old_line = old_line,
        new_line = new_line,
    })
end

--- Filter unchanged lines from old/new arrays, returning only changed pairs
--- @param old_lines string[]
--- @param new_lines string[]
--- @return agentic.ui.ToolCallDiff.FilteredLines
function M.filter_unchanged_lines(old_lines, new_lines)
    --- @type agentic.ui.ToolCallDiff.FilteredLines
    local result = { old_lines = {}, new_lines = {}, pairs = {} }

    local old_string = lines_to_diff_string(old_lines)
    local new_string = lines_to_diff_string(new_lines)

    if old_string == new_string then
        return result
    end

    local patch = diff_fn(old_string, new_string, {
        algorithm = "histogram",
        result_type = "indices",
        ctxlen = 0,
    })

    for _, hunk in ipairs(patch) do
        local start_a, count_a, start_b, count_b = unpack(hunk)
        local pair_count = math.min(count_a, count_b)

        -- Paired modifications: only include if lines differ
        for i = 0, pair_count - 1 do
            local old_line = old_lines[start_a + i]
            local new_line = new_lines[start_b + i]
            if old_line ~= new_line then
                add_modification(
                    result,
                    start_a + i,
                    start_b + i,
                    old_line,
                    new_line
                )
            end
        end

        -- Remaining deletions (old lines without corresponding new lines)
        for i = pair_count, count_a - 1 do
            add_deletion(result, start_a + i, old_lines[start_a + i])
        end

        -- Remaining insertions (new lines without corresponding old lines)
        for i = pair_count, count_b - 1 do
            add_insertion(result, start_b + i, new_lines[start_b + i])
        end
    end

    return result
end

--- Normalize lines array, handling nil and vim.NIL.
--- ACPClient pre-splits ACP text with vim.split, which produces a trailing ""
--- from \n-terminated content. Strip it to match Neovim buffer representation
--- (nvim_buf_get_lines doesn't include a trailing empty line for the final \n).
---
--- Single-strip contract: only removes one trailing "" (e.g. {"a", ""} → {"a"}).
--- Does NOT collapse multiple trailing empties ({"a", "", ""} → {"a", ""}).
--- Callers (is_empty_lines, extract_diff_blocks, diff_split_view) are expected
--- to provide pre-split input with at most one trailing "".
---
--- When no modification is needed the original table reference is returned.
--- Callers must not mutate the result; clone it first if mutation is required.
--- @param lines string[]|nil
--- @return string[]
function M.normalize_to_lines(lines)
    if not lines or lines == vim.NIL then
        return {}
    end

    -- Strip trailing "" from \n-terminated content split by ACPClient
    if #lines > 0 and lines[#lines] == "" then
        lines = vim.list_slice(lines, 1, #lines - 1)
    end

    return lines
end

--- Try fuzzy match for all occurrences, fallback to substring replacement for single-line cases
--- @param file_lines string[] File content lines
--- @param old_lines string[] Old text lines
--- @param new_lines string[] New text lines
--- @return agentic.ui.ToolCallDiff.DiffBlock[]|nil blocks Array of diff blocks or nil if no match
function M.match_or_substring_fallback(file_lines, old_lines, new_lines)
    local matches = TextMatcher.find_all_matches(file_lines, old_lines)

    if #matches > 0 then
        return vim.tbl_map(function(match)
            return {
                start_line = match.start_line,
                end_line = match.end_line,
                old_lines = old_lines,
                new_lines = new_lines,
            }
        end, matches)
    end

    -- Fallback: prefix boundary matching (ACP may send partial last line)
    local prefix_matches =
        TextMatcher.find_all_prefix_boundary_matches(file_lines, old_lines)

    if #prefix_matches > 0 then
        return vim.tbl_map(function(match)
            -- Expand partial last line to full file line
            local expanded_old = vim.list_extend({}, old_lines)
            local expanded_new = vim.list_extend({}, new_lines)
            expanded_old[#expanded_old] = expanded_old[#expanded_old]
                .. match.suffix
            if #expanded_new > 0 then
                expanded_new[#expanded_new] = expanded_new[#expanded_new]
                    .. match.suffix
            end

            return {
                start_line = match.start_line,
                end_line = match.end_line,
                old_lines = expanded_old,
                new_lines = expanded_new,
            }
        end, prefix_matches)
    end

    -- Fallback to substring replacement for single-line cases
    if #old_lines == 1 and #new_lines == 1 then
        local blocks = M._find_substring_replacements(
            file_lines,
            old_lines[1],
            new_lines[1]
        )
        return #blocks > 0 and blocks or nil
    end

    return nil
end

--- Apply one diff entry to source lines, replacing all or the first match.
--- @param source_lines string[]
--- @param old_lines string[] Old text, already normalized by the caller
--- @param new_lines string[] New text, already normalized by the caller
--- @param replace_all boolean|nil
--- @return string[]|nil modified_lines
function M.apply_diff(source_lines, old_lines, new_lines, replace_all)
    local blocks =
        M.match_or_substring_fallback(source_lines, old_lines, new_lines)
    if not blocks or #blocks == 0 then
        return nil
    end

    if not replace_all then
        blocks = { blocks[1] }
    end

    local modified = vim.deepcopy(source_lines)
    for i = #blocks, 1, -1 do
        local block = blocks[i]
        for j = block.end_line, block.start_line, -1 do
            table.remove(modified, j)
        end
        for j = #block.new_lines, 1, -1 do
            table.insert(modified, block.start_line, block.new_lines[j])
        end
    end

    return modified
end

--- Find all substring replacement occurrences in file lines
--- @param file_lines string[] File content lines
--- @param search_text string Text to search for
--- @param replace_text string Text to replace with
--- @return agentic.ui.ToolCallDiff.DiffBlock[] diff_blocks Array of diff blocks (empty if no matches)
function M._find_substring_replacements(file_lines, search_text, replace_text)
    local diff_blocks = {}

    for line_idx, line_content in ipairs(file_lines) do
        if line_content:find(search_text, 1, true) then
            -- Escape pattern for gsub
            local escaped_search =
                search_text:gsub("[%(%)%.%%%+%-%*%?%[%]%^%$]", "%%%1")
            -- Replace first occurrence in this line
            -- Use function replacement to ensure literal text (no pattern interpretation)
            local modified_line = line_content:gsub(escaped_search, function()
                return replace_text
            end, 1)

            --- @type agentic.ui.ToolCallDiff.DiffBlock
            local block = {
                start_line = line_idx,
                end_line = line_idx,
                old_lines = { line_content },
                new_lines = { modified_line },
            }

            table.insert(diff_blocks, block)
        end
    end

    return diff_blocks
end

--- @param tracker agentic.ui.MessageWriter.ToolCallBlock
--- @return boolean has_diff
function M.has_diff(tracker)
    local diffs = tracker.diffs
    return diffs ~= nil and #diffs > 0
end

--- Resolve the file a diff targets, falling back to the tool call's file_path.
--- @param diff agentic.ui.MessageWriter.ToolCallDiff|nil
--- @param tracker agentic.ui.ToolCallDiff.TrackerSource
--- @return string|nil path
function M.resolve_path(diff, tracker)
    if diff and type(diff.path) == "string" and diff.path ~= "" then
        return diff.path
    end
    if type(tracker.file_path) == "string" and tracker.file_path ~= "" then
        return tracker.file_path
    end
    return nil
end

--- Group a tool call's diffs by absolute path, preserving first-seen order.
--- @param tracker agentic.ui.ToolCallDiff.TrackerSource
--- @return agentic.ui.ToolCallDiff.PathGroup[] groups
local function group_diffs_by_path(tracker)
    --- @type agentic.ui.ToolCallDiff.PathGroup[]
    local groups = {}
    --- @type table<string, agentic.ui.ToolCallDiff.PathGroup>
    local by_key = {}

    for _, diff in ipairs(tracker.diffs or {}) do
        local path = M.resolve_path(diff, tracker)
        if path then
            local key = FileSystem.to_absolute_path(path)
            local group = by_key[key]
            if not group then
                --- @type agentic.ui.ToolCallDiff.PathGroup
                group = { path = path, key = key, diffs = {} }
                by_key[key] = group
                groups[#groups + 1] = group
            end
            group.diffs[#group.diffs + 1] = diff
        end
    end

    return groups
end

--- Diffs targeting the same file as the first diff, in array order.
--- Other files are skipped: previewing extra files opens more window pairs
--- or overwrites the single inline preview buffer.
--- @param tracker agentic.ui.ToolCallDiff.TrackerSource
--- @return string|nil path
--- @return agentic.ui.MessageWriter.ToolCallDiff[] diffs
function M.first_path_group(tracker)
    local first = (tracker.diffs or {})[1]
    if not first then
        return nil, {}
    end
    local target_path = M.resolve_path(first, tracker)
    if not target_path then
        return nil, {}
    end
    local first_group = group_diffs_by_path(tracker)[1]
    if not first_group then
        return target_path, {}
    end
    return first_group.path, first_group.diffs
end

--- Unique file paths touched by a tool call's diffs, rawInput target, and
--- locations, de-duplicated by absolute path while preserving diff paths first.
--- @param tracker agentic.ui.ToolCallDiff.TrackerSource
--- @return string[] paths
function M.resolve_paths(tracker)
    --- @type string[]
    local paths = {}
    local seen = {}
    for _, group in ipairs(group_diffs_by_path(tracker)) do
        local key = FileSystem.to_absolute_path(group.path)
        if not seen[key] then
            seen[key] = true
            paths[#paths + 1] = group.path
        end
    end

    if
        type(tracker.raw_file_path) == "string"
        and tracker.raw_file_path ~= ""
    then
        local key = FileSystem.to_absolute_path(tracker.raw_file_path)
        if not seen[key] then
            seen[key] = true
            paths[#paths + 1] = tracker.raw_file_path
        end
    end

    for _, path in ipairs(tracker.file_paths or {}) do
        if type(path) == "string" and path ~= "" then
            local key = FileSystem.to_absolute_path(path)
            if not seen[key] then
                seen[key] = true
                paths[#paths + 1] = path
            end
        end
    end

    if #paths == 0 then
        local fallback = M.resolve_path(nil, tracker)
        if fallback then
            paths[1] = fallback
        end
    end

    return paths
end

--- Unique file paths from the latest provider update, not the frozen rendered
--- diff list. Hooks use this; ACP content updates replace the whole array.
--- @param tracker agentic.ui.ToolCallDiff.TrackerSource
--- @return string[] paths
function M.resolve_latest_paths(tracker)
    if tracker.latest_paths ~= nil then
        local paths = {}
        for i, path in ipairs(tracker.latest_paths) do
            paths[i] = path
        end
        return paths
    end

    return M.resolve_paths({
        diffs = tracker.latest_diffs or tracker.diffs,
        file_path = tracker.latest_file_path or tracker.file_path,
        raw_file_path = tracker.raw_file_path,
    })
end

return M
