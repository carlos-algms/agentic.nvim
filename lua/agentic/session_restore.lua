local Logger = require("agentic.utils.logger")
local Config = require("agentic.config")
local ACPHealth = require("agentic.acp.acp_health")
local AgentInstance = require("agentic.acp.agent_instance")
local SessionRegistry = require("agentic.session_registry")

--- @class agentic.SessionRestoreContext
--- @field agent agentic.acp.ACPClient
--- @field provider_name agentic.UserConfig.ProviderName
--- @field source? agentic.SessionManager
--- @field tabpage? integer

--- @class agentic.SavedSessionPickerItem
--- @field kind "saved"
--- @field display string
--- @field session_id string
--- @field title? string
--- @field updated_at? string
--- @field sort_timestamp number
--- @field sort_fraction string
--- @field provider_name agentic.UserConfig.ProviderName

--- @alias agentic.SessionPickerItem
--- | { kind: "live", display: string, session_key: integer }
--- | agentic.SavedSessionPickerItem

--- @class agentic.SessionRestore
local SessionRestore = {}

--- @return agentic.SessionRestoreContext|nil context
local function resolve_context()
    local source = SessionRegistry.current()
    if source then
        return {
            agent = source.agent,
            provider_name = source.provider_name,
            source = source,
        }
    end

    local agent = AgentInstance.get_instance(Config.provider)
    if not agent then
        return nil
    end

    return {
        agent = agent,
        provider_name = Config.provider,
    }
end

--- @param operation string
--- @return fun(err: agentic.acp.ACPError) callback
local function notify_readiness_failure(operation)
    return function(err)
        Logger.notify(
            "Failed to "
                .. operation
                .. ": "
                .. (err.message or "provider unavailable"),
            vim.log.levels.WARN
        )
    end
end

--- @param item agentic.SessionPickerItem
--- @param supports_chunks boolean|nil
--- @return string label
local function format_picker_item(item, supports_chunks)
    if item.kind == "saved" and not supports_chunks then
        return item.display .. " " .. item.session_id
    end
    return item.display
end

--- @param context agentic.SessionRestoreContext
--- @param session_id string
--- @param title string|nil
--- @param timestamp string|integer|nil
--- @param cwd string|nil
local function restore(context, session_id, title, timestamp, cwd)
    --- @type agentic.SessionStartSpec
    local start_spec = {
        kind = "load",
        session_id = session_id,
        title = title,
        timestamp = timestamp,
        project_cwd = cwd,
    }

    -- Only a fresh target issues `session/load`; an existing manager can be
    -- shown without the provider advertising load support.
    local existing =
        SessionRegistry.find_by_acp_session_id(session_id, context.agent)
    if not existing then
        local capabilities = context.agent.agent_capabilities
        if not capabilities or not capabilities.loadSession then
            Logger.notify(
                "Agent does not support loading sessions",
                vim.log.levels.WARN
            )
            return
        end
    end

    SessionRegistry.choose_session_lifecycle(
        context.source,
        "Restore session:",
        function(destroy_source)
            --- @type agentic.SessionReplacementOpts
            local opts = { agent = context.agent, tabpage = context.tabpage }
            if context.source and not destroy_source then
                opts.retain_source = true
            end

            SessionRegistry.replace(
                context.source,
                context.provider_name,
                start_spec,
                opts
            )
        end
    )
end

--- @param agent agentic.acp.ACPClient
--- @param cwd string
--- @param on_complete fun(sessions: agentic.acp.SessionInfo[], error_message: string|nil)
local function list_provider_sessions(agent, cwd, on_complete)
    --- @type agentic.acp.SessionInfo[]
    local sessions = {}
    local seen_cursors = {}

    --- @param cursor string|nil
    local function list_page(cursor)
        agent:list_sessions(cwd, function(result, err)
            vim.schedule(function()
                if err or not result then
                    on_complete(
                        sessions,
                        err and err.message or "unknown error"
                    )
                    return
                end

                for _, session in ipairs(result.sessions) do
                    if
                        type(session) == "table"
                        and type(session.sessionId) == "string"
                    then
                        sessions[#sessions + 1] = session
                    end
                end
                local next_cursor = result.nextCursor
                if type(next_cursor) ~= "string" or next_cursor == "" then
                    on_complete(sessions, nil)
                elseif seen_cursors[next_cursor] then
                    on_complete(
                        sessions,
                        "provider repeated a session list cursor"
                    )
                else
                    seen_cursors[next_cursor] = true
                    list_page(next_cursor)
                end
            end)
        end, cursor, true)
    end

    agent:when_ready(function()
        local caps = agent.agent_capabilities
        if
            caps
            and caps.sessionCapabilities
            and caps.sessionCapabilities.list
        then
            list_page(nil)
        else
            on_complete(sessions, nil)
        end
    end, function(err)
        on_complete(sessions, err.message)
    end)
end

--- @param title string|nil
--- @return string title
local function format_title(title)
    return (type(title) == "string" and title or "(no title)")
        :gsub("\r\n", " ")
        :gsub("[\r\n]", " ")
        :sub(1, 80)
end

--- @param timestamp string
--- @return number|nil sort_timestamp
--- @return string|nil sort_fraction
local function parse_timestamp(timestamp)
    local year, month, day, hour, minute, second, suffix = timestamp:match(
        "^(%d%d%d%d)-(%d%d)-(%d%d)[Tt ](%d%d):(%d%d):(%d%d)(.*)$"
    )
    if not year then
        return nil
    end

    local fraction, timezone = suffix:match("^%.(%d+)(.*)$")
    timezone = timezone or suffix
    local offset = 0
    if timezone ~= "" and timezone:lower() ~= "z" then
        if #timezone == 3 then
            timezone = timezone .. "00"
        end
        local sign, offset_hour, offset_minute =
            timezone:match("^([+-])(%d%d):?(%d%d)$")
        if not sign then
            return nil
        end
        offset = (tonumber(offset_hour) * 60 + tonumber(offset_minute)) * 60
        if sign == "-" then
            offset = -offset
        end
    end

    -- Count Gregorian days from March so leap days fall at the end of the year.
    local calendar_year, calendar_month = tonumber(year), tonumber(month)
    if calendar_month <= 2 then
        calendar_year = calendar_year - 1
        calendar_month = calendar_month + 12
    end
    local days = 365 * calendar_year
        + math.floor(calendar_year / 4)
        - math.floor(calendar_year / 100)
        + math.floor(calendar_year / 400)
        + math.floor((153 * (calendar_month - 3) + 2) / 5)
        + tonumber(day)
    local seconds = days * 86400
        + tonumber(hour) * 3600
        + tonumber(minute) * 60
        + tonumber(second)
        - offset
    return seconds, fraction and fraction:gsub("0+$", "") or ""
end

--- @param provider_names agentic.UserConfig.ProviderName[]
--- @param context agentic.SessionRestoreContext|nil
local function show_sessions(provider_names, context)
    local cwd = vim.fn.getcwd()

    --- @type table<agentic.UserConfig.ProviderName, agentic.acp.SessionInfo[]>
    local saved = {}

    local function show_results()
        --- @type agentic.SessionPickerItem[]
        local items = {}
        --- @type table<agentic.UserConfig.ProviderName, table<string, boolean>>
        local seen_ids = {}

        local live = context and {} or SessionRegistry.list()
        for _, session in ipairs(live) do
            local session_key = session.session_key
            if session_key then
                local title = session.chat_history.title
                items[#items + 1] = {
                    kind = "live",
                    display = string.format(
                        "[%s] Live - %s (%d)",
                        session.provider_name,
                        format_title(title ~= "" and title or nil),
                        session_key
                    ),
                    session_key = session_key,
                }
                if session.session_id then
                    local ids = seen_ids[session.provider_name] or {}
                    ids[session.session_id] = true
                    seen_ids[session.provider_name] = ids
                end
            end
        end

        --- @type agentic.SavedSessionPickerItem[]
        local saved_items = {}
        for _, provider_name in ipairs(provider_names) do
            local provider = saved[provider_name]
            if provider then
                local ids = seen_ids[provider_name] or {}
                for _, session in ipairs(provider) do
                    local id = session.sessionId
                    if not ids[id] then
                        ids[id] = true
                        local updated_at = type(session.updatedAt) == "string"
                                and session.updatedAt
                            or nil
                        local sort_timestamp, sort_fraction
                        if updated_at then
                            sort_timestamp, sort_fraction =
                                parse_timestamp(updated_at)
                        end
                        local date = updated_at
                                and updated_at:sub(1, 16):gsub("T", " ")
                            or "unknown date"
                        local title = type(session.title) == "string"
                                and session.title
                            or nil
                        saved_items[#saved_items + 1] = {
                            kind = "saved",
                            display = string.format(
                                "[%s] %s - %s - %s",
                                provider_name,
                                date,
                                id:sub(1, 8),
                                format_title(title)
                            ),
                            session_id = id,
                            title = title,
                            updated_at = updated_at,
                            sort_timestamp = sort_timestamp or -math.huge,
                            sort_fraction = sort_fraction or "",
                            provider_name = provider_name,
                        }
                    end
                end
                seen_ids[provider_name] = ids
            end
        end

        table.sort(saved_items, function(left, right)
            if left.sort_timestamp ~= right.sort_timestamp then
                return left.sort_timestamp > right.sort_timestamp
            end
            if left.sort_fraction ~= right.sort_fraction then
                return left.sort_fraction > right.sort_fraction
            end
            if left.provider_name ~= right.provider_name then
                return left.provider_name < right.provider_name
            end
            return left.session_id < right.session_id
        end)
        vim.list_extend(items, saved_items)

        if #items == 0 then
            Logger.notify("No sessions found", vim.log.levels.INFO)
            return
        end

        vim.ui.select(items, {
            prompt = "Select a chat session:",
            format_item = format_picker_item,
        }, function(choice)
            if not choice then
                return
            end
            if choice.kind == "live" then
                SessionRegistry.show_session(choice.session_key)
            else
                if context then
                    restore(
                        context,
                        choice.session_id,
                        choice.title,
                        choice.updated_at
                    )
                    return
                end

                local agent = AgentInstance.get_instance(choice.provider_name)
                if not agent then
                    return
                end
                local source = SessionRegistry.visible_here()
                local tabpage = vim.api.nvim_get_current_tabpage()
                agent:when_ready(function()
                    restore({
                        agent = agent,
                        provider_name = choice.provider_name,
                        source = source,
                        tabpage = not source and tabpage or nil,
                    }, choice.session_id, choice.title, choice.updated_at, cwd)
                end, notify_readiness_failure("restore session"))
            end
        end)
    end

    local remaining = #provider_names
    local function provider_finished()
        remaining = remaining - 1
        if remaining == 0 then
            show_results()
        end
    end

    if remaining == 0 then
        show_results()
        return
    end

    for _, provider_name in ipairs(provider_names) do
        local agent, release
        if context then
            agent = context.agent
        else
            agent, release = AgentInstance.acquire_for_listing(provider_name)
        end
        if agent then
            list_provider_sessions(agent, cwd, function(sessions, error_message)
                if release then
                    release()
                end
                saved[provider_name] = sessions
                if error_message then
                    Logger.notify(
                        "Failed to list sessions for "
                            .. provider_name
                            .. ": "
                            .. error_message,
                        vim.log.levels.WARN
                    )
                end
                provider_finished()
            end)
        else
            provider_finished()
        end
    end
end

function SessionRestore.show_picker()
    local context = resolve_context()
    if context then
        show_sessions({ context.provider_name }, context)
    end
end

function SessionRestore.show_across_providers()
    --- @type agentic.UserConfig.ProviderName[]
    local available = {}
    for provider_name, config in pairs(Config.acp_providers) do
        if config and ACPHealth.is_command_available(config.command) then
            available[#available + 1] = provider_name
        end
    end
    table.sort(available)

    --- @type table<agentic.UserConfig.ProviderName, boolean>
    local selected = {}
    local function choose_providers()
        --- @type { provider?: agentic.UserConfig.ProviderName, label: string }[]
        local items = {}
        --- @type agentic.UserConfig.ProviderName[]
        local providers = {}
        for _, provider in ipairs(available) do
            local included = selected[provider]
            items[#items + 1] = {
                provider = provider,
                label = (included and "[x] " or "[ ] ") .. provider,
            }
            if included then
                providers[#providers + 1] = provider
            end
        end
        items[#items + 1] = {
            label = #providers == 0 and "Show live chats" or "Show chats",
        }
        vim.ui.select(items, {
            prompt = "Choose providers to list:",
            format_item = function(item)
                return item.label
            end,
        }, function(choice)
            if not choice then
                return
            end
            if choice.provider then
                selected[choice.provider] = not selected[choice.provider]
                vim.schedule(choose_providers)
            else
                show_sessions(providers, nil)
            end
        end)
    end

    choose_providers()
end

--- @param session_id string
function SessionRestore.restore_by_id(session_id)
    local context = resolve_context()
    if not context then
        return
    end

    context.agent:when_ready(function()
        restore(context, session_id, nil, nil)
    end, notify_readiness_failure("restore session"))
end

return SessionRestore
