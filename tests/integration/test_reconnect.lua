local assert = require("tests.helpers.assert")
local Child = require("tests.helpers.child")

describe("Reconnect session replacement", function()
    local child = Child:new()

    before_each(function()
        child.setup()
        child.lua([[
            _G.registry = require("agentic.session_registry")
            _G.agent = {
                state = "ready",
                provider_config = { name = "Test" },
                agent_capabilities = { loadSession = true },
                subscribers = {},
                cancelled = {},
                ready_callbacks = {},
                reconnect_count = 0,
                load_count = 0,
                create_count = 0,
            }
            function agent:when_ready(on_ready, on_failure)
                if self.state == "ready" then
                    vim.schedule(on_ready)
                else
                    self.ready_callbacks[#self.ready_callbacks + 1] = {
                        ready = on_ready, failure = on_failure,
                    }
                end
            end
            function agent:create_session(handlers, callback)
                self.create_count = self.create_count + 1
                local id = "session-" .. self.create_count
                self.subscribers[id] = handlers
                callback({ sessionId = id }, nil)
            end
            function agent:load_session(id, cwd, servers, handlers, callback)
                self.load_count = self.load_count + 1
                self.loaded_id = id
                self.subscribers[id] = handlers
                if self.defer_load then
                    self.load_callback = callback
                else
                    callback(self.load_error and nil or {}, self.load_error)
                end
            end
            function agent:cancel_session(id)
                self.cancelled[#self.cancelled + 1] = id
                self.subscribers[id] = nil
            end
            function agent:probe_liveness()
                self.probe_count = (self.probe_count or 0) + 1
            end
            function agent:reconnect()
                self.reconnect_count = self.reconnect_count + 1
                self.state = "connecting"
            end
            function _G.ready(err)
                agent.state = err and "error" or "ready"
                local callbacks = agent.ready_callbacks
                agent.ready_callbacks = {}
                for _, callback in ipairs(callbacks) do
                    if err then callback.failure(err) else callback.ready() end
                end
            end
            _G.source = registry.create("claude-acp", nil, agent)
        ]])
        child.flush()
        child.flush()
        child.lua([[registry.set_most_recent(source.session_key)]])
    end)

    after_each(function()
        child.stop()
    end)

    local function finish_reconnect()
        child.lua([[ready()]])
        child.flush()
        child.flush()
        child.flush()
    end

    it(
        "loads into a fresh manager without cancelling the restored subscriber",
        function()
            child.lua([[registry.reconnect(source.session_key)]])
            finish_reconnect()
            assert.equal(1, child.lua_get("agent.load_count"))
            assert.is_true(child.lua_get("registry.current() ~= source"))
            assert.equal(
                "session-1",
                child.lua_get("registry.current().session_id")
            )
            assert.equal(0, child.lua_get("#agent.cancelled"))
            assert.is_true(
                child.lua_get("agent.subscribers['session-1'] ~= nil")
            )
            assert.equal(1, child.lua_get("vim.tbl_count(registry.sessions)"))
            assert.is_true(
                child.lua_get("registry.current():can_submit_prompt()")
            )
        end
    )

    it("creates a fresh conversation when loading is unsupported", function()
        child.lua([[
            agent.agent_capabilities.loadSession = false
            registry.reconnect(source.session_key)
        ]])
        finish_reconnect()
        assert.equal(2, child.lua_get("agent.create_count"))
        assert.equal(
            "session-2",
            child.lua_get("registry.current().session_id")
        )
    end)

    it("offers provider recovery when Stop gets no probe reply", function()
        child.lua([[
            local transport_module = require("agentic.acp.acp_transport")
            local provider = "claude-acp"
            local next_session = 0
            local restarts = 0
            local frozen = false

            transport_module.create_stdio_transport = function(_, callbacks)
                return {
                    start = function()
                        callbacks.on_state_change("connected")
                    end,
                    stop = function()
                        restarts = restarts + 1
                        frozen = false
                        callbacks.on_state_change("disconnected")
                    end,
                    send = function(_, data)
                        local request = vim.json.decode(data)
                        local result
                        if request.method == "initialize" then
                            result = {
                                protocolVersion = 1,
                                agentCapabilities = { loadSession = true },
                            }
                        elseif request.method == "session/new" then
                            next_session = next_session + 1
                            result = { sessionId = "live-" .. next_session }
                        elseif request.method == "_agentic/ping" and not frozen then
                            result = {}
                        elseif request.method == "session/load" then
                            result = {}
                        end
                        if result then
                            callbacks.on_message({ id = request.id, result = result })
                        end
                        return true
                    end,
                }
            end

            _G.stop_provider = require("agentic.acp.agent_instance").get_instance(provider)
            _G.live_chat = registry.create(provider, nil, stop_provider)
            _G.freeze_provider = function()
                frozen = true
            end
            _G.restart_count = function()
                return restarts
            end
        ]])
        child.flush()
        child.lua([[
            local defer = vim.defer_fn
            vim.defer_fn = function(callback, delay)
                if delay == 5000 then
                    _G.expire_probe = callback
                    return assert(vim.uv.new_timer())
                end
                return defer(callback, delay)
            end
            vim.ui.select = function(_, opts, on_choice)
                _G.restart_prompt = opts.prompt
                _G.confirm_restart = on_choice
            end
            registry.show_session(live_chat.session_key)
            _G.submitted = live_chat:_handle_input_submit("hello")
            freeze_provider()
            require("agentic").stop_generation()
            if expire_probe then expire_probe() end
        ]])

        assert.is_true(child.lua_get("submitted"))
        assert.equal(
            "Agent is not responding. Restart it?",
            child.lua_get("restart_prompt")
        )
        assert.equal(0, child.lua_get("restart_count()"))
        child.lua([[confirm_restart("Yes")]])
        child.flush()
        child.flush()

        assert.equal(1, child.lua_get("restart_count()"))
        assert.is_true(child.lua_get("registry.current() ~= live_chat"))
        assert.equal("live-1", child.lua_get("registry.current().session_id"))
        assert.is_true(
            child.lua_get("registry.get(source.session_key) == source")
        )
    end)

    it("retries recovery after a confirmed restart while reloading", function()
        child.lua([[
            agent.defer_load = true
            registry.reconnect(source.session_key)
        ]])
        finish_reconnect()
        assert.equal(1, child.lua_get("agent.load_count"))
        assert.is_true(child.lua_get("source.reconnecting"))

        child.lua([[
            registry.reconnect(source.session_key)
            agent.defer_load = false
            registry.reconnect_agent(agent, true)
        ]])
        finish_reconnect()
        assert.equal(1, child.lua_get("agent.probe_count"))
        assert.equal(2, child.lua_get("agent.reconnect_count"))
        assert.equal(2, child.lua_get("agent.load_count"))
        assert.equal(
            "session-1",
            child.lua_get("registry.current().session_id")
        )
        assert.is_true(child.lua_get("registry.current() ~= source"))
    end)

    it("keeps hidden recovery hidden", function()
        child.lua([[registry.reconnect(source.session_key)]])
        finish_reconnect()
        assert.is_true(child.lua_get("registry.current() ~= source"))
        assert.is_true(
            child.lua_get(
                "registry.current().widget:get_visible_tab_id() == nil"
            )
        )
    end)

    it("preserves placement for a visible source", function()
        child.lua([[
            registry.show_session(source.session_key)
            _G.source_tab = source.widget:get_visible_tab_id()
            registry.reconnect(source.session_key)
        ]])
        finish_reconnect()
        assert.is_true(child.lua_get("registry.current() ~= source"))
        assert.equal(
            child.lua_get("source_tab"),
            child.lua_get("registry.current().widget:get_visible_tab_id()")
        )
    end)

    it("coalesces retries until the replacement finishes loading", function()
        child.lua([[
            agent.defer_load = true
            registry.reconnect(source.session_key)
            registry.reconnect(source.session_key)
        ]])
        finish_reconnect()
        child.lua([[registry.reconnect(source.session_key)]])
        assert.equal(1, child.lua_get("agent.reconnect_count"))
        assert.equal(1, child.lua_get("agent.load_count"))
        child.lua([[agent.load_callback({}, nil)]])
        child.flush()
        child.flush()
        assert.is_true(child.lua_get("registry.current() ~= source"))
    end)

    it("keeps the source after a load failure and allows retry", function()
        child.lua([[
            agent.load_error = { code = -1, message = "load failed" }
            registry.reconnect(source.session_key)
        ]])
        finish_reconnect()
        assert.is_true(child.lua_get("registry.current() == source"))
        assert.equal(1, child.lua_get("vim.tbl_count(registry.sessions)"))
        child.lua([[
            agent.load_error = nil
            registry.reconnect(source.session_key)
        ]])
        finish_reconnect()
        assert.equal(2, child.lua_get("agent.load_count"))
        assert.equal(
            "session-1",
            child.lua_get("registry.current().session_id")
        )
    end)

    it("allows retry after initialization fails", function()
        child.lua([[
            registry.reconnect(source.session_key)
            ready({ code = -1, message = "initialize failed" })
            registry.reconnect(source.session_key)
        ]])
        assert.equal(2, child.lua_get("agent.reconnect_count"))
        finish_reconnect()
        assert.equal(1, child.lua_get("agent.load_count"))
    end)

    it("does not restore a source destroyed before readiness", function()
        child.lua([[
            registry.reconnect(source.session_key)
            registry.destroy(source.session_key)
        ]])
        finish_reconnect()
        assert.equal(0, child.lua_get("agent.load_count"))
        assert.equal(0, child.lua_get("vim.tbl_count(registry.sessions)"))
    end)

    it("allows retry after the pending recovery target is destroyed", function()
        child.lua([[
            agent.defer_load = true
            registry.reconnect(source.session_key)
        ]])
        finish_reconnect()
        child.lua([[
            for key, session in pairs(registry.sessions) do
                if session ~= source then registry.destroy(key) end
            end
        ]])
        child.flush()
        child.lua([[registry.reconnect(source.session_key)]])
        assert.equal(2, child.lua_get("agent.reconnect_count"))
    end)

    it(
        "does not restart a provider while the source is still starting",
        function()
            child.lua([[
            agent.state = "connecting"
            _G.pending = registry.create("claude-acp", nil, agent)
            registry.reconnect(pending.session_key)
        ]])
            assert.equal(0, child.lua_get("agent.reconnect_count"))
            assert.is_true(
                child.lua_get("registry.get(pending.session_key) == pending")
            )
        end
    )

    describe("with a second session on the same agent", function()
        before_each(function()
            child.lua([[
                registry.show_session(source.session_key)
                _G.source_tab = vim.api.nvim_get_current_tabpage()
                _G.other = registry.create("claude-acp", nil, agent)
            ]])
            child.flush()
            child.flush()
            child.lua([[
                vim.cmd("tabnew")
                registry.show_session(other.session_key)
                _G.other_tab = vim.api.nvim_get_current_tabpage()
                vim.api.nvim_set_current_tabpage(source_tab)
            ]])
        end)

        it("respawns once and restores every session in its tab", function()
            assert.equal("session-2", child.lua_get("other.session_id"))
            child.lua([[registry.reconnect(source.session_key)]])
            finish_reconnect()
            assert.equal(1, child.lua_get("agent.reconnect_count"))
            assert.equal(2, child.lua_get("agent.load_count"))
            assert.is_true(
                child.lua_get("registry.get(other.session_key) == nil")
            )
            child.lua([[
                _G.restored_other =
                    registry.find_by_acp_session_id("session-2", agent)
            ]])
            assert.is_true(
                child.lua_get(
                    "restored_other ~= nil and restored_other ~= other"
                )
            )
            assert.equal(
                child.lua_get("other_tab"),
                child.lua_get("restored_other.widget:get_visible_tab_id()")
            )
            assert.is_true(child.lua_get("restored_other:can_submit_prompt()"))
        end)

        it("ignores a second reconnect from another session", function()
            child.lua([[
                agent.defer_load = true
                registry.reconnect(source.session_key)
                registry.reconnect(other.session_key)
            ]])
            assert.is_true(child.lua_get("other.reconnecting"))
            assert.equal(1, child.lua_get("agent.reconnect_count"))
        end)
    end)

    it(
        "does not restart a provider while another session is starting",
        function()
            child.lua([[
                agent.state = "connecting"
                _G.pending = registry.create("claude-acp", nil, agent)
                registry.reconnect(source.session_key)
            ]])
            assert.is_true(
                child.lua_get("registry._start_attempts[pending] ~= nil")
            )
            assert.equal(0, child.lua_get("agent.reconnect_count"))
            assert.is_false(child.lua_get("source.reconnecting"))
        end
    )

    it(
        "cancels a stalled startup and restores existing chats on probe restart",
        function()
            child.lua([[
            agent.defer_load = true
            _G.pending = registry.create("claude-acp", {
                kind = "load", session_id = "stalled",
            }, agent)
        ]])
            child.flush()
            child.lua([[
            _G.started_load = agent.loaded_id
            agent.defer_load = false
            registry.reconnect_agent(agent, true)
        ]])
            finish_reconnect()

            assert.equal("stalled", child.lua_get("started_load"))
            assert.equal(1, child.lua_get("agent.reconnect_count"))
            assert.is_true(
                child.lua_get("registry.get(pending.session_key) == nil")
            )
            assert.equal(
                "session-1",
                child.lua_get("registry.current().session_id")
            )
            assert.is_true(child.lua_get("registry.current() ~= source"))
        end
    )

    it(
        "starts a session requested during reconnect on the respawned process",
        function()
            child.lua([[
                registry.reconnect(source.session_key)
                _G.fresh = registry.create("claude-acp", nil, agent)
            ]])
            child.flush()
            assert.equal(1, child.lua_get("agent.create_count"))
            finish_reconnect()
            assert.equal(2, child.lua_get("agent.create_count"))
            assert.equal("session-2", child.lua_get("fresh.session_id"))
            assert.is_true(child.lua_get("fresh:can_submit_prompt()"))
            assert.is_true(
                child.lua_get(
                    "registry.find_by_acp_session_id('session-1', agent) ~= source"
                )
            )
            assert.equal(1, child.lua_get("agent.reconnect_count"))
            assert.equal(0, child.lua_get("#agent.cancelled"))
        end
    )

    it("reuses a restore requested while the provider is respawning", function()
        child.lua([[
            registry.reconnect(source.session_key)
            _G.restored = registry.replace(source, source.provider_name, {
                kind = "load", session_id = "session-1",
            }, { agent = agent })
        ]])
        finish_reconnect()
        assert.equal(1, child.lua_get("agent.load_count"))
        assert.is_true(child.lua_get("registry.current() == restored"))
        assert.equal(1, child.lua_get("vim.tbl_count(registry.sessions)"))
    end)

    it("cleans up a late load after source destruction", function()
        child.lua([[
            agent.defer_load = true
            registry.reconnect(source.session_key)
        ]])
        finish_reconnect()
        child.lua([[
            registry.destroy(source.session_key)
            agent.load_callback({}, nil)
        ]])
        child.flush()
        child.flush()
        assert.equal(0, child.lua_get("vim.tbl_count(registry.sessions)"))
        assert.is_true(child.lua_get("agent.subscribers['session-1'] == nil"))
    end)
end)
