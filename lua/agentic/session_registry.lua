local Logger = require("agentic.utils.logger")
local Config = require("agentic.config")
local DefaultConfig = require("agentic.config_default")
local ACPHealth = require("agentic.acp.acp_health")
local AgentInstance = require("agentic.acp.agent_instance")
local BufHelpers = require("agentic.utils.buf_helpers")
local SessionManager = require("agentic.session_manager")
local SessionStarter = require("agentic.session_starter")

local KEEP_CURRENT_SESSION = "Keep current session in the background"
local DESTROY_CURRENT_SESSION = "Destroy current session"
local NIL_REPLACEMENT_SOURCE = {}

--- @class agentic.SessionRegistry
--- @field sessions table<integer, agentic.SessionManager|nil> Keyed by session key
--- @field _next_id integer Last assigned session key
--- @field _most_recent? agentic.SessionManager
--- @field _previous_most_recent? agentic.SessionManager The one `_most_recent` displaced
--- @field _start_attempts table<agentic.SessionManager, agentic.SessionStartAttempt>
local SessionRegistry = {
    sessions = {},
    _next_id = 0,
    _most_recent = nil,
    _previous_most_recent = nil,
    _start_attempts = {},
}

--- The recency cursors can outlive a destroyed session.
--- @param session agentic.SessionManager|nil
--- @return agentic.SessionManager|nil
local function registered(session)
    local session_key = session and session.session_key

    if session_key and SessionRegistry.sessions[session_key] == session then
        return session
    end

    return nil
end

--- @param session agentic.SessionManager|nil
local function remember_most_recent(session)
    if session == SessionRegistry._most_recent then
        return
    end

    SessionRegistry._previous_most_recent = SessionRegistry._most_recent
    SessionRegistry._most_recent = session
end

--- @param session_key integer
--- @return integer|nil tabpage
local function find_remembered_session(session_key)
    local tabs = vim.api.nvim_list_tabpages()
    for _, tabpage in ipairs(tabs) do
        if vim.t[tabpage].agentic_last_session_key == session_key then
            return tabpage
        end
    end
end

--- @param session agentic.SessionManager
--- @return integer|nil key
local function startup_fallback(session)
    local key = session.startup_fallback_key
    local fallback = key and SessionRegistry.get(key)
    if
        key
        and fallback
        and not fallback.widget:get_visible_tab_id()
        and not find_remembered_session(key)
    then
        return key
    end
end

--- @param session agentic.SessionManager
--- @param session_key integer
local function bypass_startup_fallback(session, session_key)
    -- A start attempt can finish before its scheduled failure handler runs.
    for _, candidate in pairs(SessionRegistry.sessions) do
        if candidate.startup_fallback_key == session_key then
            candidate.startup_fallback_key = session.startup_fallback_key
        end
    end
end

--- @return agentic.SessionManager|nil session
local function session_in_current_tab()
    local visible = SessionRegistry.visible_here()
    if visible then
        return visible
    end

    local key = vim.t.agentic_last_session_key
    local remembered = key and SessionRegistry.get(key)
    if remembered and not remembered.widget:get_visible_tab_id() then
        return remembered
    end
end

--- @type fun(source: agentic.SessionManager|nil, target: agentic.SessionManager, opts: agentic.SessionReplacementOpts, destroy_target_on_rollback: boolean): boolean
local commit_replacement

--- @param provider_name agentic.UserConfig.ProviderName|nil Defaults to `Config.provider`
--- @param start_spec agentic.SessionStartSpec|nil Defaults to a new session
--- @param agent agentic.acp.ACPClient|nil
--- @return agentic.SessionManager|nil
function SessionRegistry.create(provider_name, start_spec, agent)
    provider_name = provider_name or Config.provider
    agent = agent or AgentInstance.get_instance(provider_name)
    if not agent then
        Logger.debug("Session creation aborted: No configured ACP provider")
        return nil
    end

    local ok, session = pcall(function()
        return SessionManager:new(agent, provider_name, function(current)
            SessionRegistry.choose_session_lifecycle(
                current,
                "New session:",
                function(destroy_source)
                    --- @type agentic.SessionReplacementOpts
                    local opts = { agent = current.agent }
                    if not destroy_source then
                        opts.retain_source = true
                    end

                    SessionRegistry.replace(
                        current,
                        current.provider_name,
                        { kind = "new" },
                        opts
                    )
                end
            )
        end)
    end)

    if not ok then
        Logger.debug("Session creation failed:", session)
        return nil
    end

    if not session then
        return nil
    end

    local session_key = SessionRegistry._next_id + 1
    SessionRegistry._next_id = session_key
    session.session_key = session_key
    SessionRegistry.sessions[session_key] = session
    session.widget.session_key = session_key

    session:on_session_ready(function()
        session.startup_fallback_key = nil
    end, function()
        if SessionRegistry.sessions[session_key] ~= session then
            return
        end

        local tabpage = find_remembered_session(session_key)
        if tabpage then
            vim.t[tabpage].agentic_last_session_key = startup_fallback(session)
        end
        bypass_startup_fallback(session, session_key)
        SessionRegistry.destroy(session_key)
    end)
    local attempt
    local spec = start_spec or { kind = "new" }
    attempt = SessionStarter.start(agent, spec, function(is_replaying)
        return session:prepare_start(spec, is_replaying)
    end, function(result, err)
        if SessionRegistry._start_attempts[session] == attempt then
            SessionRegistry._start_attempts[session] = nil
        end
        session:complete_start(spec, result, err)
    end)
    SessionRegistry._start_attempts[session] = attempt

    return session
end

--- Register one commit callback per source/target pair while startup is pending.
--- @param source agentic.SessionManager|nil
--- @param target agentic.SessionManager
--- @param opts agentic.SessionReplacementOpts
--- @param destroy_target_on_rollback boolean
local function await_replacement(
    source,
    target,
    opts,
    destroy_target_on_rollback
)
    local source_token = source or NIL_REPLACEMENT_SOURCE
    local pending = target.pending_replacement_sources or {}
    if pending[source_token] then
        return
    end

    pending[source_token] = true
    target.pending_replacement_sources = pending

    local function clear_pending()
        pending[source_token] = nil
        if next(pending) == nil then
            target.pending_replacement_sources = nil
        end
    end

    target:on_session_ready(function()
        clear_pending()
        commit_replacement(source, target, opts, destroy_target_on_rollback)
    end, function()
        clear_pending()
        local target_key = target.session_key
        if
            destroy_target_on_rollback
            and target_key
            and SessionRegistry.sessions[target_key] == target
        then
            SessionRegistry.destroy(target_key)
        end
    end)
end

--- @param source agentic.SessionManager|nil
--- @param target agentic.SessionManager
--- @return boolean
local function replacement_is_pending(source, target)
    local source_token = source or NIL_REPLACEMENT_SOURCE
    local pending = target.pending_replacement_sources
    return pending ~= nil and pending[source_token] == true
end

--- @class agentic.SessionReplacementOpts
--- @field agent? agentic.acp.ACPClient
--- @field prepare? fun(source: agentic.SessionManager, target: agentic.SessionManager): boolean?
--- @field retain_source? boolean
--- @field show_opts? agentic.ui.ChatWidget.ShowOpts
--- @field fallback_tabpage? integer
--- @field tabpage? integer Destination for a source-less restore

--- @param source agentic.SessionManager|nil
--- @param provider_name agentic.UserConfig.ProviderName
--- @param start_spec agentic.SessionStartSpec
--- @param opts agentic.SessionReplacementOpts|nil
--- @return agentic.SessionManager|nil target
function SessionRegistry.replace(source, provider_name, start_spec, opts)
    opts = opts or {}
    local agent = opts.agent or AgentInstance.get_instance(provider_name)
    if not agent then
        return nil
    end

    if start_spec.kind == "load" then
        local existing =
            SessionRegistry.find_by_acp_session_id(start_spec.session_id, agent)
        if existing then
            if existing == source then
                return existing
            end

            if replacement_is_pending(source, existing) then
                return existing
            elseif existing:owns_ready_acp_session(start_spec.session_id) then
                commit_replacement(source, existing, opts, false)
            else
                await_replacement(source, existing, opts, false)
            end
            return existing
        end
    end

    local target = SessionRegistry.create(provider_name, start_spec, agent)
    if not target then
        return nil
    end

    await_replacement(source, target, opts, true)

    return target
end

--- Load a stale manager's conversation on the respawned process and swap the
--- new manager in once its session is ready.
--- @param source agentic.SessionManager
local function replace_after_reconnect(source)
    local session_key = source.session_key
    if not session_key or SessionRegistry.get(session_key) ~= source then
        return
    end

    local session_id = source.chat_history.session_id
    local caps = source.agent.agent_capabilities
    --- @type agentic.SessionStartSpec
    local spec = { kind = "new" }
    if session_id and caps and caps.loadSession then
        spec = {
            kind = "load",
            session_id = session_id,
            title = source.chat_history.title,
            timestamp = source.chat_history.timestamp,
        }
    end

    local existing = spec.kind == "load"
            and SessionRegistry.find_by_acp_session_id(
                spec.session_id,
                source.agent
            )
        or nil
    local target = existing
        or SessionRegistry.create(source.provider_name, spec, source.agent)
    if not target then
        source.reconnecting = false
        return
    end
    target.reconnect_source_key = session_key
    if not existing and spec.kind == "load" then
        target.config_options:restore_snapshot(source.config_options:snapshot())
    end
    local function finish()
        source.reconnecting = false
        target.reconnect_source_key = nil
    end
    target:on_session_ready(finish, finish)
    await_replacement(source, target, {}, existing == nil)
end

--- Respawn the provider of the given session and replace every manager on
--- that provider, since all of them lose their ACP session with the process.
--- @param session_key integer
function SessionRegistry.reconnect(session_key)
    local requested = SessionRegistry.get(session_key)
    if not requested then
        return
    end
    SessionRegistry.reconnect_agent(requested.agent)
end

--- @param agent agentic.acp.ACPClient
--- @param interrupt_startups boolean|nil
function SessionRegistry.reconnect_agent(agent, interrupt_startups)
    --- @type agentic.SessionManager[]
    local sources = {}
    --- @type table<agentic.SessionManager, agentic.SessionStartAttempt>
    local pending = {}
    --- @type table<integer, boolean>
    local pending_reloads = {}
    for _, session in pairs(SessionRegistry.sessions) do
        if session.agent == agent then
            local attempt = SessionRegistry._start_attempts[session]
            if not interrupt_startups and (attempt or session.reconnecting) then
                agent:probe_liveness()
                return
            end
            if attempt then
                pending[session] = attempt
                if session.reconnect_source_key then
                    pending_reloads[session.reconnect_source_key] = true
                end
            else
                sources[#sources + 1] = session
            end
        end
    end
    for _, source in ipairs(sources) do
        if source.reconnecting and not pending_reloads[source.session_key] then
            return
        end
    end
    for session, attempt in pairs(pending) do
        if session.reconnect_source_key and session.session_key then
            SessionRegistry.destroy(session.session_key)
        else
            attempt:cancel()
        end
    end
    table.sort(sources, function(a, b)
        return (a.session_key or 0) < (b.session_key or 0)
    end)

    for _, source in ipairs(sources) do
        source.reconnecting = true
        source.is_generating = false
        source.status_animation:stop()
        source.permission_manager:clear()

        -- The old process owns this ID. Keep it in history for recovery/retry,
        -- but relinquish the live claim before a new manager subscribes to the
        -- same ID. Otherwise destroying the source cancels the replacement's
        -- subscriber.
        source.session_id = nil
    end

    Logger.notify("Reconnecting to agent…", vim.log.levels.INFO)
    agent:reconnect()
    agent:when_ready(function()
        for _, source in ipairs(sources) do
            replace_after_reconnect(source)
        end
    end, function(err)
        for _, source in ipairs(sources) do
            source.reconnecting = false
        end
        Logger.notify(
            "Failed to reconnect: " .. err.message,
            vim.log.levels.ERROR
        )
    end)
end

--- @param source agentic.SessionManager|nil
--- @param target agentic.SessionManager
--- @param opts agentic.SessionReplacementOpts
--- @param destroy_target_on_rollback boolean
--- @return boolean committed
commit_replacement = function(source, target, opts, destroy_target_on_rollback)
    local target_key = target.session_key
    if not target_key or SessionRegistry.sessions[target_key] ~= target then
        return false
    end

    local function rollback_target()
        if destroy_target_on_rollback then
            SessionRegistry.destroy(target_key)
        end
    end

    if source == target then
        return true
    end

    if not source then
        -- A source-less start has no continuity donor, even if unrelated hidden
        -- sessions remain registered.
        target.widget.size = target.widget.size or {}
        local tabpage = opts.tabpage
        if not tabpage or tabpage == vim.api.nvim_get_current_tabpage() then
            SessionRegistry.show_session(target_key, opts.show_opts)
        elseif vim.api.nvim_tabpage_is_valid(tabpage) then
            local winid = vim.api.nvim_tabpage_get_win(tabpage)
            local show_opts = vim.tbl_extend(
                "force",
                opts.show_opts or {},
                { focus_prompt = false }
            )
            vim.api.nvim_win_call(winid, function()
                SessionRegistry.show_session(target_key, show_opts)
            end)
        end
        return true
    end

    local source_key = source.session_key
    if not source_key or SessionRegistry.sessions[source_key] ~= source then
        rollback_target()
        return false
    end

    if opts.prepare then
        local ok, prepared = pcall(opts.prepare, source, target)
        if not ok then
            Logger.notify(
                "Session replacement prepare error: " .. vim.inspect(prepared)
            )
            rollback_target()
            return false
        elseif prepared == false then
            rollback_target()
            return false
        end
    end

    local source_tab = source.widget:get_visible_tab_id()
    local anchor = source_tab
            and source.widget:find_first_non_widget_window(source_tab)
        or nil
    local usable_anchor = anchor and BufHelpers.is_win_usable(anchor)

    if source_tab and not usable_anchor then
        rollback_target()
        return false
    elseif usable_anchor then
        -- `ChatWidget:show` inherits from registry recency after `show_session`
        -- captures the source's live size. Make this source the exact donor.
        SessionRegistry.set_most_recent(source_key)
        local show_opts = vim.tbl_deep_extend(
            "force",
            opts.show_opts or {},
            { focus_prompt = false }
        )
        local shown, show_err = pcall(vim.api.nvim_win_call, anchor, function()
            SessionRegistry.show_session(target_key, show_opts)
        end)
        if not shown then
            Logger.notify(
                "Session replacement placement error: " .. vim.inspect(show_err)
            )
            rollback_target()
            if SessionRegistry.sessions[source_key] == source then
                SessionRegistry.set_most_recent(source_key)
                local restored, restore_err = pcall(
                    vim.api.nvim_win_call,
                    anchor,
                    function()
                        SessionRegistry.show_session(source_key, {
                            focus_prompt = false,
                        })
                    end
                )
                if not restored then
                    Logger.notify(
                        "Session replacement rollback placement error: "
                            .. vim.inspect(restore_err)
                    )
                end
            end
            return false
        end
    else
        SessionRegistry.set_most_recent(target_key)
        if not find_remembered_session(target_key) then
            local tabpage = find_remembered_session(source_key)
            local fallback_tabpage = opts.fallback_tabpage
            if
                not tabpage
                and fallback_tabpage
                and vim.api.nvim_tabpage_is_valid(fallback_tabpage)
                and not vim.t[fallback_tabpage].agentic_last_session_key
            then
                tabpage = fallback_tabpage
            end
            if tabpage then
                vim.t[tabpage].agentic_last_session_key = target_key
            end
        end
    end

    if
        not opts.retain_source
        and SessionRegistry.sessions[source_key] == source
    then
        SessionRegistry.destroy(source_key)
    end

    return true
end

--- @param source agentic.SessionManager|nil
--- @param target agentic.SessionManager
--- @param opts agentic.SessionReplacementOpts|nil
--- @return boolean committed
function SessionRegistry.commit_replacement(source, target, opts)
    return commit_replacement(source, target, opts or {}, false)
end

--- @return agentic.SessionManager|nil
function SessionRegistry.visible_here()
    local current_tab = vim.api.nvim_get_current_tabpage()

    for _, session in pairs(SessionRegistry.sessions) do
        if session.widget:get_visible_tab_id() == current_tab then
            return session
        end
    end

    return nil
end

--- @param session_key integer
--- @return agentic.SessionManager|nil
function SessionRegistry.get(session_key)
    return SessionRegistry.sessions[session_key]
end

--- The live session already holding an ACP session ID on this provider, if any.
--- @param acp_session_id string
--- @param agent agentic.acp.ACPClient
--- @return agentic.SessionManager|nil
function SessionRegistry.find_by_acp_session_id(acp_session_id, agent)
    for _, session in pairs(SessionRegistry.sessions) do
        local attempt = SessionRegistry._start_attempts[session]
        if
            session.agent == agent
            and (
                session.session_id == acp_session_id
                or (attempt and attempt:has_session_id(acp_session_id))
            )
        then
            return session
        end
    end

    return nil
end

--- Visible here, else most recently visible. Never creates.
--- @return agentic.SessionManager|nil
function SessionRegistry.current()
    return SessionRegistry.visible_here()
        or registered(SessionRegistry._most_recent)
end

--- Resolve a session, creating one if needed.
--- @param callback fun(session: agentic.SessionManager)|nil
--- @return agentic.SessionManager|nil
function SessionRegistry.resolve_or_create(callback)
    local instance
    local per_tab = Config.settings.new_session_per_tab
    if per_tab then
        instance = session_in_current_tab()
    else
        instance = SessionRegistry.current()
    end
    if not instance then
        instance = SessionRegistry.create(nil, { kind = "new" })
        if instance and per_tab then
            vim.t.agentic_last_session_key = instance.session_key
        end
    end

    -- Not done in `create`, which must leave `_most_recent` on the previous
    -- session while the new widget reads its size.
    if instance then
        remember_most_recent(instance)
    end

    if instance and callback then
        local ok, err = pcall(callback, instance)

        if not ok then
            Logger.notify("Session create callback error: " .. vim.inspect(err))
        end
    end

    return instance
end

--- Resolves whether a source session stays alive before another session starts.
--- @param session agentic.SessionManager|nil
--- @param prompt string
--- @param on_selected fun(destroy_session: boolean)
function SessionRegistry.choose_session_lifecycle(session, prompt, on_selected)
    if not session then
        on_selected(false)
        return
    end

    vim.ui.select({
        KEEP_CURRENT_SESSION,
        DESTROY_CURRENT_SESSION,
    }, {
        prompt = prompt,
    }, function(choice)
        if choice == KEEP_CURRENT_SESSION then
            on_selected(false)
        elseif choice == DESTROY_CURRENT_SESSION then
            on_selected(true)
        end
    end)
end

--- Creates an additional session after resolving the current one's lifecycle.
--- @param on_created fun(session: agentic.SessionManager)
--- @param provider_name agentic.UserConfig.ProviderName|nil
--- @param cwd_callback agentic.UserConfig.SessionCwdFn|nil
function SessionRegistry.create_with_current_session_guard(
    on_created,
    provider_name,
    cwd_callback
)
    local current = session_in_current_tab()

    --- @param destroy_current boolean
    local function create(destroy_current)
        local session = SessionRegistry.create(provider_name, {
            kind = "new",
            cwd = cwd_callback,
        })

        if not session then
            return
        end

        on_created(session)

        local current_key = current and current.session_key
        if destroy_current and current_key then
            session:on_session_ready(function()
                if SessionRegistry.get(current_key) == current then
                    SessionRegistry.destroy(current_key)
                end
            end)
        end
    end

    SessionRegistry.choose_session_lifecycle(current, "New session:", create)
end

--- @param session_key integer
function SessionRegistry.destroy(session_key)
    local session = SessionRegistry.sessions[session_key]

    if not session then
        return
    end

    local recovery_source = session.reconnect_source_key
        and SessionRegistry.get(session.reconnect_source_key)
    if recovery_source then
        recovery_source.reconnecting = false
    end

    SessionRegistry.sessions[session_key] = nil

    local tabpage = find_remembered_session(session_key)
    if tabpage then
        vim.t[tabpage].agentic_last_session_key = nil
    end

    if SessionRegistry._most_recent == session then
        remember_most_recent(SessionRegistry.list()[1])
    end

    -- AFTER the repoint above, which can demote `session` into this cursor.
    if SessionRegistry._previous_most_recent == session then
        SessionRegistry._previous_most_recent = nil
    end

    local attempt = SessionRegistry._start_attempts[session]
    SessionRegistry._start_attempts[session] = nil
    if attempt then
        attempt:cancel()
    end

    local ok, err = pcall(session.destroy, session)
    if not ok then
        Logger.debug("Session destroy error:", err)
    end

    -- AFTER the registry removal above and `session.destroy` (which unregisters the
    -- widget): the refresh reads the LIVE session count and widget registry, so running
    -- it earlier sees the dying session.
    -- Required lazily: `ui.window_decoration` requires this module back.
    require("agentic.ui.window_decoration").refresh_buffer_names()
end

--- Destroys the session visible in this tab.
function SessionRegistry.destroy_current()
    local session = SessionRegistry.visible_here()
    local session_key = session and session.session_key

    if session_key then
        SessionRegistry.destroy(session_key)
    end
end

--- Recency order: `_most_recent`, the one it displaced, then ascending key.
--- @return agentic.SessionManager[] sessions
function SessionRegistry.list()
    --- @type integer[]
    local keys = {}

    for key in pairs(SessionRegistry.sessions) do
        keys[#keys + 1] = key
    end

    table.sort(keys)

    --- @type agentic.SessionManager[]
    local sessions = {}
    --- @type table<agentic.SessionManager, boolean>
    local seen = {}

    --- @param session agentic.SessionManager|nil
    local function push(session)
        if session and not seen[session] then
            seen[session] = true
            sessions[#sessions + 1] = session
        end
    end

    push(registered(SessionRegistry._most_recent))
    push(registered(SessionRegistry._previous_most_recent))

    for _, key in ipairs(keys) do
        push(SessionRegistry.sessions[key])
    end

    return sessions
end

--- The only path that switches a session between tabpages (ADR 0008): at most one
--- visible widget per tab, at most one tab per session.
--- Hide runs before show: `hide` captures the outgoing size that `show` reads.
--- @param session_key integer
--- @param opts agentic.ui.ChatWidget.ShowOpts|agentic.ui.ChatWidget.AddToContextOpts|nil
function SessionRegistry.show_session(session_key, opts)
    local target = SessionRegistry.sessions[session_key]

    if
        not target or (target.session_creation_failed and not target.session_id)
    then
        return
    end

    local current_tab = vim.api.nvim_get_current_tabpage()

    for _, session in pairs(SessionRegistry.sessions) do
        if
            session ~= target
            and session.widget:get_visible_tab_id() == current_tab
        then
            -- keep_insert: a show follows this tick and `stopinsert` latches past it
            session.widget:hide(true)
        end
    end

    local target_tab = target.widget:get_visible_tab_id()

    if target_tab and target_tab ~= current_tab then
        target.widget:hide(true)
    end

    remember_most_recent(target)
    target.widget:show(opts)

    if target.widget:get_visible_tab_id() == current_tab then
        local previous_tab = find_remembered_session(session_key)
        if previous_tab and previous_tab ~= current_tab then
            vim.t[previous_tab].agentic_last_session_key =
                startup_fallback(target)
        end

        local tab_state = vim.t[current_tab]
        local previous_key = tab_state.agentic_last_session_key
        if
            previous_key ~= session_key
            and SessionRegistry._start_attempts[target]
        then
            bypass_startup_fallback(target, session_key)
            target.startup_fallback_key = previous_key
        end
        tab_state.agentic_last_session_key = session_key
    end
end

--- Points `_most_recent` at a session WITHOUT showing it.
--- @param session_key integer
function SessionRegistry.set_most_recent(session_key)
    local session = SessionRegistry.sessions[session_key]

    if session then
        remember_most_recent(session)
    end
end

--- @param on_selected fun(provider_name: agentic.UserConfig.ProviderName|nil) nil when cancelled
function SessionRegistry.select_provider(on_selected)
    local available_providers = ACPHealth.get_default_provider_names()

    --- @class _ProviderStatus
    --- @field name string
    --- @field installed boolean

    --- @type _ProviderStatus[]
    local healthy_providers = {}

    --- @type _ProviderStatus[]
    local unhealthy_providers = {}

    for _, provider_name in ipairs(available_providers) do
        local provider_config = Config.acp_providers[provider_name]
        if
            provider_config
            and ACPHealth.is_command_available(provider_config.command)
        then
            healthy_providers[#healthy_providers + 1] = {
                name = provider_name,
                installed = true,
            }
        else
            unhealthy_providers[#unhealthy_providers + 1] = {
                name = provider_name,
                installed = false,
            }
        end
    end

    local function sort_by_name(left, right)
        return left.name < right.name
    end

    table.sort(healthy_providers, sort_by_name)
    table.sort(unhealthy_providers, sort_by_name)

    local providers = healthy_providers
    if not Config.provider_switcher.hide_unhealthy_providers then
        vim.list_extend(providers, unhealthy_providers)
    elseif #providers == 0 then
        Logger.notify(
            "No healthy providers found. Showing unavailable providers."
        )
        providers = unhealthy_providers
    end

    local current = SessionRegistry.current()
    local current_provider = current and current.provider_name
        or Config.provider

    vim.ui.select(providers, {
        prompt = "Select an ACP provider for the new session:",
        snacks = {
            sort = {
                fields = { "installed", "score:desc", "idx" },
            },
        },
        --- @param item _ProviderStatus
        format_item = function(item)
            local label = item.name

            if label == current_provider then
                label = label .. " (current)"
            elseif label == DefaultConfig.provider then
                label = label .. " (default)"
            end

            label = label
                .. (item.installed and " ✓ available" or " ✗ not installed")

            return label
        end,
    }, function(selected_provider)
        on_selected(selected_provider and selected_provider.name)
    end)
end

return SessionRegistry
