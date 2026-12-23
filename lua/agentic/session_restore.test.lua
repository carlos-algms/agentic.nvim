local assert = require("tests.helpers.assert")
local spy = require("tests.helpers.spy")

describe("Saved session listing and restore", function()
    local SessionRestore
    local Config
    local original_provider
    local original_providers
    local SessionRegistry
    local AgentInstance
    local Logger
    local replace_stub
    local find_stub
    local commit_stub
    local notify_stub
    local select_stub
    local lifecycle_stub
    local schedule_stub
    local current_stub
    local acquire_stub
    local get_instance_stub
    local extra_stubs

    local function new_agent()
        local agent = {
            agent_capabilities = {
                loadSession = true,
                sessionCapabilities = { list = true },
            },
            list_calls = 0,
        }

        function agent:when_ready(on_ready, on_failure)
            self.ready_callback = on_ready
            self.failure_callback = on_failure
        end

        function agent:list_sessions(cwd, callback, cursor)
            self.list_calls = self.list_calls + 1
            self.list_cwd = cwd
            local page = cursor and self.list_pages[cursor] or self.list_result
            callback(page or { sessions = {} }, self.list_error)
        end

        return agent
    end

    local function use_context(agent, source)
        current_stub:returns(source)
        get_instance_stub:returns(agent)
        if source then
            source.agent = agent
            source.provider_name = "claude-acp"
        end
    end

    before_each(function()
        extra_stubs = {}
        SessionRegistry = require("agentic.session_registry")
        AgentInstance = require("agentic.acp.agent_instance")
        Config = require("agentic.config")
        original_provider = Config.provider
        Config.provider = "claude-agent-acp"
        original_providers = Config.acp_providers
        Config.acp_providers =
            { ["claude-agent-acp"] = { command = vim.v.progpath } }
        Logger = require("agentic.utils.logger")
        replace_stub = spy.stub(SessionRegistry, "replace")
        find_stub = spy.stub(SessionRegistry, "find_by_acp_session_id")
        commit_stub = spy.stub(SessionRegistry, "commit_replacement")
        notify_stub = spy.stub(Logger, "notify")
        select_stub = spy.stub(vim.ui, "select")
        lifecycle_stub = spy.stub(SessionRegistry, "choose_session_lifecycle")
        lifecycle_stub:invokes(function(_session, _prompt, on_selected)
            on_selected(false)
        end)
        schedule_stub = spy.stub(vim, "schedule")
        schedule_stub:invokes(function(callback)
            callback()
        end)
        current_stub = spy.stub(SessionRegistry, "current")
        get_instance_stub = spy.stub(AgentInstance, "get_instance")
        acquire_stub = spy.stub(AgentInstance, "acquire_for_listing")
        acquire_stub:invokes(function(provider)
            return AgentInstance.get_instance(provider), function() end
        end)
        extra_stubs[#extra_stubs + 1] = acquire_stub

        package.loaded["agentic.session_restore"] = nil
        SessionRestore = require("agentic.session_restore")
    end)

    after_each(function()
        for session_key in pairs(SessionRegistry.sessions) do
            SessionRegistry.sessions[session_key] = nil
        end
        SessionRegistry._most_recent = nil
        SessionRegistry._previous_most_recent = nil
        for _, stub in ipairs(extra_stubs) do
            stub:revert()
        end
        replace_stub:revert()
        find_stub:revert()
        commit_stub:revert()
        notify_stub:revert()
        select_stub:revert()
        lifecycle_stub:revert()
        schedule_stub:revert()
        current_stub:revert()
        Config.provider = original_provider
        Config.acp_providers = original_providers
        get_instance_stub:revert()
        package.loaded["agentic.session_restore"] = nil
    end)

    local function choose_providers(providers)
        SessionRestore.show_across_providers()
        assert.spy(acquire_stub).was.called(0)
        for _, provider in ipairs(providers) do
            local items, _, choose =
                unpack(select_stub.calls[#select_stub.calls])
            for _, item in ipairs(items) do
                if item.provider == provider then
                    choose(item)
                    break
                end
            end
        end
        local items, _, choose = unpack(select_stub.calls[#select_stub.calls])
        select_stub:reset()
        choose(items[#items])
    end

    it(
        "starts no provider when cross-provider selection is cancelled",
        function()
            SessionRestore.show_across_providers()
            local _, _, choose = unpack(select_stub.calls[1])
            choose(nil)
            assert.spy(get_instance_stub).was.called(0)
            assert.spy(acquire_stub).was.called(0)
        end
    )

    it("lists saved sessions without creating a manager", function()
        Config.acp_providers["codex-acp"] = { command = vim.v.progpath }
        local agent = new_agent()
        agent.list_result = {
            sessions = {
                { sessionId = "one", cwd = "/tmp", title = "One" },
            },
        }

        use_context(agent, nil)
        SessionRestore.show_picker()
        assert.spy(get_instance_stub).was.called(1)
        assert.spy(acquire_stub).was.called(0)
        assert.equal(0, agent.list_calls)
        agent.ready_callback(agent)

        assert.equal(1, agent.list_calls)
        assert.spy(replace_stub).was.called(0)
        assert.spy(select_stub).was.called(1)
    end)

    it(
        "lists selected providers and reacquires the provider of the chosen chat",
        function()
            local claude = new_agent()
            local codex = new_agent()
            local offline = new_agent()
            Config.acp_providers["codex-acp"] = { command = vim.v.progpath }
            Config.acp_providers["offline-acp"] = { command = vim.v.progpath }
            Config.acp_providers["unselected-acp"] =
                { command = vim.v.progpath }
            Config.acp_providers["missing-acp"] =
                { command = "agentic-missing-acp" }
            local agents = {
                ["claude-agent-acp"] = claude,
                ["codex-acp"] = codex,
                ["offline-acp"] = offline,
            }
            get_instance_stub:invokes(function(provider)
                return agents[provider]
            end)
            claude.list_result = {
                sessions = {
                    17,
                    { sessionId = "undated", title = "Undated Claude chat" },
                    {
                        sessionId = "shared-id",
                        title = "Claude chat",
                        updatedAt = "2026-08-09T12:15:00.000000001Z",
                    },
                },
            }
            codex.list_result = {
                sessions = {
                    {
                        sessionId = "shared-id",
                        title = "Codex chat",
                        updatedAt = "2026-08-09T11:15:00.000000002-01:00",
                    },
                },
                nextCursor = "page-2",
            }
            codex.list_pages = {
                ["page-2"] = {
                    sessions = {
                        {
                            sessionId = "two",
                            title = "Older Codex chat",
                            updatedAt = "2026-08-09T12:30:00+01",
                        },
                    },
                },
            }

            local releases = spy.new()
            acquire_stub:invokes(function(provider)
                return agents[provider],
                    function()
                        releases(provider)
                    end
            end)
            choose_providers({ "claude-agent-acp", "codex-acp", "offline-acp" })
            assert.spy(acquire_stub).was.called(3)
            codex.ready_callback(codex)
            offline.failure_callback({ code = -32000, message = "Offline" })
            assert.spy(select_stub).was.called(0)
            claude.ready_callback(claude)
            assert.spy(releases).was.called(3)
            assert.spy(releases).was.called_with("offline-acp")
            assert.spy(get_instance_stub).was.called(0)

            local items, _, choose = unpack(select_stub.calls[1])
            assert.equal(4, #items)
            assert.equal(vim.fn.getcwd(), codex.list_cwd)
            assert.equal(2, codex.list_calls)
            assert.equal("Codex chat", items[1].title)
            assert.equal("Claude chat", items[2].title)
            assert.equal("Older Codex chat", items[3].title)
            assert.equal("Undated Claude chat", items[4].title)
            choose(items[1])
            codex.ready_callback(codex)

            assert.equal("codex-acp", replace_stub.calls[1][2])
            assert.equal("shared-id", replace_stub.calls[1][3].session_id)
            assert.equal(vim.fn.getcwd(), replace_stub.calls[1][3].project_cwd)
            assert.equal(codex, replace_stub.calls[1][4].agent)
        end
    )

    it("opens a live chat directly and omits its saved duplicate", function()
        local agent = new_agent()
        agent.list_result = {
            sessions = { { sessionId = "one", title = "Saved duplicate" } },
        }
        use_context(agent, nil)
        SessionRegistry.sessions[1] = {
            agent = agent,
            provider_name = "claude-agent-acp",
            session_key = 1,
            session_id = "one",
            chat_history = { title = "Live chat" },
        }
        local show_stub = spy.stub(SessionRegistry, "show_session")
        extra_stubs[#extra_stubs + 1] = show_stub

        choose_providers({ "claude-agent-acp" })
        agent.ready_callback(agent)
        local items, _, choose = unpack(select_stub.calls[1])
        assert.equal(1, #items)
        choose(items[1])

        assert.spy(show_stub).was.called_with(1)
        assert.spy(replace_stub).was.called(0)
    end)

    it("creates one load target only after selection", function()
        local agent = new_agent()
        agent.list_result = {
            sessions = {
                { sessionId = "one", cwd = "/tmp", title = "One" },
            },
        }
        use_context(agent, nil)
        SessionRestore.show_picker()
        agent.ready_callback(agent)
        assert.spy(replace_stub).was.called(0)
        local items, _, on_choice = unpack(select_stub.calls[1])
        on_choice(items[1])

        assert.spy(replace_stub).was.called(1)
        local spec = replace_stub.calls[1][3]
        assert.equal("load", spec.kind)
        assert.equal("one", spec.session_id)
    end)

    it("creates nothing when a nil-source picker is cancelled", function()
        local agent = new_agent()
        agent.list_result = {
            sessions = { { sessionId = "one", cwd = "/tmp" } },
        }
        local on_choice
        select_stub:invokes(function(_items, _opts, callback)
            on_choice = callback
        end)

        use_context(agent, nil)
        SessionRestore.show_picker()
        agent.ready_callback(agent)
        on_choice(nil)

        assert.spy(replace_stub).was.called(0)
    end)

    it("waits for readiness and lists exactly once", function()
        local agent = new_agent()

        use_context(agent, nil)
        SessionRestore.show_picker()
        assert.equal(0, agent.list_calls)
        agent.ready_callback(agent)
        assert.equal(1, agent.list_calls)
    end)

    it("creates nothing when readiness fails", function()
        local agent = new_agent()

        use_context(agent, nil)
        SessionRestore.show_picker()
        agent.failure_callback({ code = -32000, message = "offline" })

        assert.equal(0, agent.list_calls)
        assert.spy(replace_stub).was.called(0)
        assert.spy(notify_stub).was.called_with(
            "Failed to list sessions for claude-agent-acp: offline",
            vim.log.levels.WARN
        )
    end)

    it("reports restore readiness failures as restore failures", function()
        local agent = new_agent()

        use_context(agent, nil)
        SessionRestore.restore_by_id("one")
        agent.failure_callback({ code = -32000, message = "offline" })

        assert
            .spy(notify_stub).was
            .called_with("Failed to restore session: offline", vim.log.levels.WARN)
    end)

    it("creates no placeholder when provider resolution fails", function()
        current_stub:returns(nil)
        get_instance_stub:returns(nil)

        SessionRestore.show_picker()

        assert.spy(get_instance_stub).was.called(1)
        assert.spy(replace_stub).was.called(0)
        assert.spy(select_stub).was.called(0)
    end)

    it("passes nil source with no prepare callback", function()
        local agent = new_agent()

        use_context(agent, nil)
        SessionRestore.restore_by_id("one")
        agent.ready_callback(agent)

        assert.spy(replace_stub).was.called(1)
        assert.is_nil(replace_stub.calls[1][1])
        local opts = replace_stub.calls[1][4]
        assert.equal(agent, opts.agent)
        assert.is_nil(opts.prepare)
    end)

    it("offers to keep the source before restoring another session", function()
        local agent = new_agent()
        local source = { session_key = 1 }

        use_context(agent, source)
        SessionRestore.restore_by_id("one")
        agent.ready_callback(agent)

        assert
            .spy(lifecycle_stub).was
            .called_with(source, "Restore session:", lifecycle_stub.calls[1][3])
        assert.spy(replace_stub).was.called_with(
            source,
            "claude-acp",
            { kind = "load", session_id = "one" },
            { agent = agent, retain_source = true }
        )
    end)

    it("destroys the source only when that choice is selected", function()
        local agent = new_agent()
        local source = { session_key = 1 }
        lifecycle_stub:invokes(function(_session, _prompt, on_selected)
            on_selected(true)
        end)

        use_context(agent, source)
        SessionRestore.restore_by_id("one")
        agent.ready_callback(agent)

        assert.spy(replace_stub).was.called_with(
            source,
            "claude-acp",
            { kind = "load", session_id = "one" },
            { agent = agent }
        )
    end)

    it("removes the only nil-source target when loading fails", function()
        local agent = new_agent()
        local target = { session_key = 22 }
        function target:on_session_ready(_on_ready, on_failure)
            self.failure_callback = on_failure
        end

        replace_stub:revert()
        local create_stub = spy.stub(SessionRegistry, "create")
        create_stub:returns(target)
        extra_stubs[#extra_stubs + 1] = create_stub
        local destroy_stub = spy.stub(SessionRegistry, "destroy")
        extra_stubs[#extra_stubs + 1] = destroy_stub
        SessionRegistry.sessions[22] = target

        use_context(agent, nil)
        SessionRestore.restore_by_id("one")
        agent.ready_callback(agent)
        target.failure_callback(target)

        assert.spy(destroy_stub).was.called_with(22)
    end)

    it("shows a successful target while retaining its source", function()
        local agent = new_agent()
        local current_tab = vim.api.nvim_get_current_tabpage()
        local current_win = vim.api.nvim_get_current_win()
        local source = {
            session_key = 21,
            widget = {
                get_visible_tab_id = function()
                    return current_tab
                end,
                find_first_non_widget_window = function()
                    return current_win
                end,
            },
        }
        local target = { session_key = 22 }
        function target:on_session_ready(on_ready, on_failure)
            self.ready_callback = on_ready
            self.failure_callback = on_failure
        end

        replace_stub:revert()
        commit_stub:revert()
        local create_stub = spy.stub(SessionRegistry, "create")
        create_stub:returns(target)
        extra_stubs[#extra_stubs + 1] = create_stub
        local events = {}
        local show_stub = spy.stub(SessionRegistry, "show_session")
        show_stub:invokes(function()
            events[#events + 1] = "show"
        end)
        extra_stubs[#extra_stubs + 1] = show_stub
        local destroy_stub = spy.stub(SessionRegistry, "destroy")
        destroy_stub:invokes(function()
            events[#events + 1] = "destroy"
        end)
        extra_stubs[#extra_stubs + 1] = destroy_stub
        SessionRegistry.sessions[21] = source
        SessionRegistry.sessions[22] = target

        use_context(agent, source)
        SessionRestore.restore_by_id("one")
        agent.ready_callback(agent)
        target.ready_callback(target)

        assert.same({ "show" }, events)
        assert.spy(destroy_stub).was.called(0)
        assert.equal(source, SessionRegistry.sessions[21])
    end)

    it("leaves the source intact when its load target fails", function()
        local agent = new_agent()
        local source = { session_key = 21 }
        local target = { session_key = 22 }
        function target:on_session_ready(on_ready, on_failure)
            self.ready_callback = on_ready
            self.failure_callback = on_failure
        end

        replace_stub:revert()
        local create_stub = spy.stub(SessionRegistry, "create")
        create_stub:returns(target)
        extra_stubs[#extra_stubs + 1] = create_stub
        local destroy_stub = spy.stub(SessionRegistry, "destroy")
        extra_stubs[#extra_stubs + 1] = destroy_stub
        SessionRegistry.sessions[21] = source
        SessionRegistry.sessions[22] = target

        use_context(agent, source)
        SessionRestore.restore_by_id("one")
        agent.ready_callback(agent)
        target.failure_callback(target)

        assert.spy(destroy_stub).was.called_with(22)
        assert.equal(source, SessionRegistry.sessions[21])
    end)

    it(
        "delegates retained success and rollback to registry replacement",
        function()
            local agent = new_agent()
            local source = { session_key = 1 }

            use_context(agent, source)
            SessionRestore.restore_by_id("one")
            agent.ready_callback(agent)

            assert.spy(replace_stub).was.called_with(
                source,
                "claude-acp",
                { kind = "load", session_id = "one" },
                { agent = agent, retain_source = true }
            )
        end
    )

    it("delegates an existing target to registry replacement", function()
        local agent = new_agent()
        local source = { session_key = 1 }
        find_stub:returns({ session_key = 2 })

        use_context(agent, source)
        SessionRestore.restore_by_id("one")
        agent.ready_callback(agent)

        assert.spy(replace_stub).was.called_with(
            source,
            "claude-acp",
            { kind = "load", session_id = "one" },
            { agent = agent, retain_source = true }
        )
        assert.spy(commit_stub).was.called(0)
    end)

    it("delegates the same-manager target to the registry no-op", function()
        local agent = new_agent()
        local source = { session_key = 1 }
        find_stub:returns(source)

        use_context(agent, source)
        SessionRestore.restore_by_id("one")
        agent.ready_callback(agent)

        assert.spy(commit_stub).was.called(0)
        assert.spy(replace_stub).was.called(1)
    end)

    it("reuses an existing target without load capability", function()
        local agent = new_agent()
        agent.agent_capabilities.loadSession = false
        local source = { session_key = 1 }
        find_stub:returns({ session_key = 2 })

        use_context(agent, source)
        SessionRestore.restore_by_id("one")
        agent.ready_callback(agent)

        assert.spy(replace_stub).was.called(1)
        assert.spy(notify_stub).was.called(0)
    end)

    it("deduplicates repeated restore while the target is pending", function()
        local agent = new_agent()
        local source = { session_key = 1 }
        local target = { ready_callback_count = 0 }
        function target:owns_ready_acp_session()
            return false
        end
        function target:on_session_ready(callback)
            self.ready_callback_count = self.ready_callback_count + 1
            self.ready_callback = callback
        end
        find_stub:returns(target)
        replace_stub:revert()

        use_context(agent, source)
        SessionRestore.restore_by_id("one")
        agent.ready_callback(agent)
        use_context(agent, source)
        SessionRestore.restore_by_id("one")
        agent.ready_callback(agent)

        assert.equal(1, target.ready_callback_count)
    end)

    it("rejects unsupported load without creating a target", function()
        local agent = new_agent()
        agent.agent_capabilities.loadSession = false

        use_context(agent, nil)
        SessionRestore.restore_by_id("one")
        agent.ready_callback(agent)

        assert.spy(replace_stub).was.called(0)
        assert.spy(notify_stub).was.called(1)
    end)

    it("passes optional list metadata only in the local start spec", function()
        local agent = new_agent()
        local source = {
            session_key = 1,
            widget = "source widget",
            chat_history = { title = "source title" },
        }
        agent.list_result = {
            sessions = {
                {
                    sessionId = "one",
                    cwd = "/tmp",
                    title = "Local title",
                    updatedAt = "2026-08-09T12:00:00Z",
                },
            },
        }
        local items
        local on_choice
        select_stub:invokes(function(values, _opts, callback)
            items = values
            on_choice = callback
        end)

        use_context(agent, source)
        local visible = spy.stub(SessionRegistry, "visible_here")
            :returns(source)
        extra_stubs[#extra_stubs + 1] = visible
        SessionRestore.show_picker()
        agent.ready_callback(agent)
        on_choice(items[1])

        local spec = replace_stub.calls[1][3]
        assert.equal("Local title", spec.title)
        assert.equal("2026-08-09T12:00:00Z", spec.timestamp)
        assert.equal(source, replace_stub.calls[1][1])
        assert.same(
            { agent = agent, retain_source = true },
            replace_stub.calls[1][4]
        )
        assert.equal("source widget", source.widget)
        assert.equal("source title", source.chat_history.title)
    end)

    it(
        "shows a short ID and clean title while searching the full ID",
        function()
            local agent = new_agent()
            local session_id = "abcdef1234567890"
            local title = "Line one\r\nLine two\nLine three\r"
                .. string.rep("x", 90)
            agent.list_result = {
                sessions = {
                    {
                        sessionId = session_id,
                        title = title,
                        updatedAt = "2026-08-09T12:00:00Z",
                    },
                },
            }

            use_context(agent, nil)
            SessionRestore.show_picker()
            agent.ready_callback(agent)

            local item = select_stub.calls[1][1][1]
            local format_item = select_stub.calls[1][2].format_item
            local expected = "[claude-agent-acp] 2026-08-09 12:00 - abcdef12 - "
                .. ("Line one Line two Line three " .. string.rep("x", 90)):sub(
                    1,
                    80
                )
            assert.equal(expected, item.display)
            assert.equal(expected, format_item(item, true))
            assert.equal(expected .. " " .. session_id, format_item(item))
            assert.equal(title, item.title)
            assert.equal(session_id, item.session_id)
        end
    )
end)
