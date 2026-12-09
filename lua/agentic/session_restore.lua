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

--- @alias agentic.SessionPickerItem
--- | { kind: "live", display: string, session_key: integer }
--- | { kind: "saved", display: string, session_id: string, title?: string, updated_at?: string, provider_name: agentic.UserConfig.ProviderName, agent: agentic.acp.ACPClient }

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
        end, cursor)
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

function SessionRestore.show_picker()
    local cwd = vim.fn.getcwd()
    local provider_names = {}
    for provider_name, config in pairs(Config.acp_providers) do
        if config and ACPHealth.is_command_available(config.command) then
            provider_names[#provider_names + 1] = provider_name
        end
    end
    table.sort(provider_names)

    --- @type table<agentic.UserConfig.ProviderName, { agent: agentic.acp.ACPClient, sessions: agentic.acp.SessionInfo[] }>
    local saved = {}

    local function show_results()
        --- @type agentic.SessionPickerItem[]
        local items = {}
        --- @type table<agentic.acp.ACPClient, table<string, boolean>>
        local seen_ids = {}

        for _, session in ipairs(SessionRegistry.list()) do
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
                    local ids = seen_ids[session.agent] or {}
                    ids[session.session_id] = true
                    seen_ids[session.agent] = ids
                end
            end
        end

        for _, provider_name in ipairs(provider_names) do
            local provider = saved[provider_name]
            if provider then
                local ids = seen_ids[provider.agent] or {}
                for _, session in ipairs(provider.sessions) do
                    local id = session.sessionId
                    if not ids[id] then
                        ids[id] = true
                        local updated_at = type(session.updatedAt) == "string"
                                and session.updatedAt
                            or nil
                        local date = updated_at
                                and updated_at:sub(1, 16):gsub("T", " ")
                            or "unknown date"
                        local title = type(session.title) == "string"
                                and session.title
                            or nil
                        items[#items + 1] = {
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
                            provider_name = provider_name,
                            agent = provider.agent,
                        }
                    end
                end
                seen_ids[provider.agent] = ids
            end
        end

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
                local source = SessionRegistry.visible_here()
                restore({
                    agent = choice.agent,
                    provider_name = choice.provider_name,
                    source = source,
                    tabpage = not source and vim.api.nvim_get_current_tabpage()
                        or nil,
                }, choice.session_id, choice.title, choice.updated_at, cwd)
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
        local agent = AgentInstance.get_instance(provider_name)
        if agent then
            list_provider_sessions(agent, cwd, function(sessions, error_message)
                saved[provider_name] = { agent = agent, sessions = sessions }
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
