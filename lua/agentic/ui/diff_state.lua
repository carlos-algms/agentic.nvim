--- Preview index over agentic.ui.DiffState.
--- @class agentic.ui.DiffStateIndex
local M = {}

--- @param state agentic.ui.DiffState|nil
--- @param bufnr integer
--- @return boolean tracked
function M.is_tracked(state, bufnr)
    if not state then
        return false
    end
    if state.preview_bufnr == bufnr then
        return true
    end
    local previews = state.preview_bufnrs
    return previews ~= nil and previews[bufnr] ~= nil
end

--- @param state agentic.ui.DiffState|nil
--- @param bufnr integer
--- @return integer|nil winid
function M.winid_for(state, bufnr)
    if not state then
        return nil
    end
    local previews = state.preview_bufnrs
    if previews and previews[bufnr] ~= nil then
        return previews[bufnr]
    end
    if state.preview_bufnr == bufnr then
        return state.preview_winid
    end
    return nil
end

--- @param state agentic.ui.DiffState|nil
--- @return integer[] bufnrs
function M.all_bufnrs(state)
    --- @type integer[]
    local result = {}
    local previews = state and state.preview_bufnrs
    if previews then
        for bufnr in pairs(previews) do
            result[#result + 1] = bufnr
        end
    end
    local primary_bufnr = state and state.preview_bufnr
    if primary_bufnr and M.winid_for(state, primary_bufnr) ~= nil then
        local seen = false
        for _, bufnr in ipairs(result) do
            if bufnr == primary_bufnr then
                seen = true
                break
            end
        end
        if not seen then
            result[#result + 1] = primary_bufnr
        end
    end
    return result
end

--- @param state agentic.ui.DiffState|nil
--- @return integer|nil bufnr
function M.active_bufnr(state)
    return state and state.preview_bufnr or nil
end

--- @param state agentic.ui.DiffState|nil
--- @param bufnr integer
--- @param winid integer
function M.track(state, bufnr, winid)
    if not state then
        return
    end
    local previews = state.preview_bufnrs
    if not previews then
        previews = {}
        state.preview_bufnrs = previews
    end
    for candidate_bufnr, candidate_winid in pairs(previews) do
        if candidate_bufnr ~= bufnr and candidate_winid == winid then
            previews[candidate_bufnr] = nil
        end
    end
    state.preview_bufnr = bufnr
    state.preview_winid = winid
    previews[bufnr] = winid
end

--- @param state agentic.ui.DiffState|nil
--- @param bufnr integer
function M.untrack(state, bufnr)
    if not state then
        return
    end
    local previews = state.preview_bufnrs
    if previews then
        previews[bufnr] = nil
    end
    if state.preview_bufnr ~= bufnr then
        return
    end
    local next_bufnr
    local next_winid
    if previews then
        for candidate_bufnr, candidate_winid in pairs(previews) do
            if not next_bufnr or candidate_bufnr < next_bufnr then
                next_bufnr = candidate_bufnr
                next_winid = candidate_winid
            end
        end
    end
    state.preview_bufnr = next_bufnr
    state.preview_winid = next_winid
end

return M
