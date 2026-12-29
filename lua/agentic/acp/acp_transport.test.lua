local MiniTest = require("mini.test")
local assert = require("tests.helpers.assert")
local spy = require("tests.helpers.spy")

describe("ACPTransport shutdown", function()
    local Transport = require("agentic.acp.acp_transport")
    local Logger = require("agentic.utils.logger")
    local spawn, kill, pipe, defer, wait, notify
    local transport, reconnect, message, state

    before_each(function()
        spawn = spy.stub(vim.uv, "spawn")
        spawn:invokes(function()
            local process = {
                close = spy.new(),
                is_closing = function()
                    return false
                end,
            }
            return process, 123456789
        end)
        kill = spy.stub(vim.uv, "kill")
        pipe = spy.stub(vim.uv, "new_pipe")
        pipe:invokes(function()
            return { close = spy.new(), read_start = spy.new() }
        end)
        defer = spy.stub(vim, "defer_fn")
        wait = spy.stub(vim, "wait")
        wait:returns(false)
        notify = spy.stub(Logger, "notify")
        reconnect = spy.new()
        message = spy.new()
        state = spy.new()
        transport = Transport.create_stdio_transport({
            command = "/bin/cat",
            enable_reconnect = true,
            max_reconnect_attempts = 1,
        }, {
            on_message = function(msg)
                message(msg)
            end,
            on_state_change = function(value)
                state(value)
            end,
            on_reconnect = function()
                reconnect()
            end,
        })
        transport:start()
    end)

    after_each(function()
        notify:revert()
        wait:revert()
        defer:revert()
        pipe:revert()
        kill:revert()
        spawn:revert()
    end)

    it("signals without waiting and closes the process only on exit", function()
        local process = transport.process
        transport:stop()
        transport:stop()
        assert.spy(wait).was.called(0)
        assert.spy(kill).was.called(2)
        assert.spy(process.close).was.called(0)
        spawn.calls[1][3](0, 15)
        assert.spy(process.close).was.called(1)
        assert.spy(defer).was.called(0)
    end)

    it("suppresses a reconnect queued before stop", function()
        spawn.calls[1][3](0, 9)
        assert.spy(defer).was.called(1)
        transport:stop()
        defer.calls[1][1]()
        assert.spy(reconnect).was.called(0)
    end)

    it("reports a timeout without closing a live handle", function()
        local process = transport.process
        transport:stop()
        transport:wait_for_exit(25)
        assert.spy(notify).was.called(1)
        assert.equal(wait.calls[1][1], 25)
        assert.spy(process.close).was.called(0)
    end)

    it("does not close the new child when the previous run exits", function()
        local previous = transport.process
        transport:stop()
        transport:start()
        local current = transport.process
        spawn.calls[1][3](0, 15)
        assert.spy(previous.close).was.called(1)
        assert.spy(current.close).was.called(0)
        assert.spy(defer).was.called(0)
    end)

    it("only reconnects the new run after a restart", function()
        spawn.calls[1][3](0, 9)
        assert.spy(defer).was.called(1)
        transport:stop()
        transport:start()
        defer.calls[1][1]()
        assert.spy(reconnect).was.called(0)
        spawn.calls[2][3](0, 9)
        assert.spy(defer).was.called(2)
        defer.calls[2][1]()
        assert.spy(reconnect).was.called(1)
    end)

    it("waits for both runs if the replacement exits first", function()
        transport:stop()
        transport:start()
        transport:stop()
        transport:wait_for_exit(25)
        local reaped = wait.calls[1][2]
        spawn.calls[2][3](0, 15)
        assert.is_false(reaped())
        spawn.calls[1][3](0, 15)
        assert.is_true(reaped())
    end)

    it("accepts buffered output until a replacement takes over", function()
        local old_stdout = transport.stdout
        local read = old_stdout.read_start.calls[1][2]
        spawn.calls[1][3](0, 9)
        read(nil, '{"id":1}\n')
        assert.spy(message).was.called_with({ id = 1 })
        transport:start()
        state:reset()
        read(nil, '{"id":2}\n')
        read("old pipe error")
        assert.spy(message).was.called(1)
        assert.spy(state).was.called(0)
        assert.spy(old_stdout.close).was.called(1)
    end)
end)

-- Real-subprocess tests for ACPTransport. We bypass `tests/helpers/child.lua`
-- because its `setup()` mocks `agentic.acp.acp_transport`; here we need the
-- real module to spawn a real process.
--
-- This is the canonical exception to the "MUST stub `agentic.acp.acp_transport`"
-- rule in `tests/AGENTS.md`: that rule exists for tests that *use* the
-- transport. This file *tests* the transport itself, so spawning a real
-- subprocess is the whole point. No provider binary is spawned; only local
-- shell/coreutils fixtures.

describe("spawns a detached process group so stop kills descendants", function()
    local child

    before_each(function()
        child = MiniTest.new_child_neovim()
        child.restart({ "-i", "NONE", "-u", "NONE" })
        child.lua("vim.opt.rtp:prepend(...)", { vim.fn.getcwd() })
    end)

    after_each(function()
        child.stop()
    end)

    --- @param pid integer
    --- @return boolean alive
    local function is_alive(pid)
        vim.fn.system({ "kill", "-0", tostring(pid) })
        return vim.v.shell_error == 0
    end

    --- @param pid integer
    --- @param timeout_ms integer
    --- @return boolean died
    local function wait_for_death(pid, timeout_ms)
        local deadline = vim.uv.hrtime() + timeout_ms * 1e6
        while vim.uv.hrtime() < deadline do
            if not is_alive(pid) then
                return true
            end
            vim.uv.sleep(25)
        end
        return false
    end

    it("reaps the stopped child before VimLeavePre returns", function()
        local pid = child.lua([[
            require("agentic").setup({})
            local AgentInstance = require("agentic.acp.agent_instance")
            local Transport = require("agentic.acp.acp_transport")
            local transport = Transport.create_stdio_transport({
                command = "/bin/cat",
            }, {
                on_state_change = function() end,
                on_message = function() end,
                on_reconnect = function() end,
            })
            transport:start()
            AgentInstance._instances.test = {
                transport = transport,
                stop = function() transport:stop() end,
            }
            return transport.pid
        ]])
        assert.is_not_nil(pid)
        assert.is_true(is_alive(pid))

        local reaped = child.lua(
            [[
            vim.api.nvim_exec_autocmds("VimLeavePre", { group = "AgenticCleanup" })
            return vim.uv.kill(..., 0) == nil
        ]],
            { pid }
        )
        assert.is_true(reaped)
    end)

    it("runs signal cleanup on the main loop without waiting", function()
        child.lua([[
            local AgentInstance = require("agentic.acp.agent_instance")
            local signals = {}
            local start = vim.uv.signal_start
            vim.uv.signal_start = function(handler, signal, callback)
                handler:close()
                signals[signal] = callback
            end
            require("agentic").setup({})
            vim.uv.signal_start = start
            _G.waited = false
            _G.transport = {wait_for_exit = function() _G.waited = true end}
            AgentInstance._instances.test = {
                stop = function() _G.stopped_in_fast_event = vim.in_fast_event() end,
                transport = _G.transport,
            }
            local timer = assert(vim.uv.new_timer())
            timer:start(0, 0, function()
                timer:close()
                _G.signal_in_fast_event = vim.in_fast_event()
                signals.sigterm()
            end)
        ]])
        child.api.nvim_eval("1")
        assert.is_true(child.lua_get("_G.signal_in_fast_event"))
        assert.is_false(child.lua_get("_G.stopped_in_fast_event"))
        assert.is_false(child.lua_get("_G.waited"))

        child.lua(
            [[vim.api.nvim_exec_autocmds("VimLeavePre", { group = "AgenticCleanup" })]]
        )
        assert.is_true(child.lua_get("_G.waited"))
    end)

    it(
        "kills descendant processes when wrapper does not forward signals",
        function()
            -- Reproduces the codex-acp.js orphan bug: the npm wrapper uses
            -- spawnSync with no signal handlers, so SIGTERM kills the wrapper
            -- but leaves its native child reparented to PID 1.
            --
            -- Wrapper:
            --   1. fork a long-sleeping grandchild
            --   2. emit its PID as a JSON line on stdout
            --   3. `exec cat` so the foreground process holds stdin open
            --      without any signal trap. SIGTERM => cat dies, sleep orphans.
            --
            -- The backgrounded `sleep` is in the same session/pgrp as the
            -- foreground shell because `detached = true` already called
            -- `setsid` at spawn time and `sh -c` does not create a new pgrp
            -- without job control. See ADR 0006.
            local got_pid = child.lua([[
                local Transport = require("agentic.acp.acp_transport")
                _G.t = {}
                _G.transport = Transport.create_stdio_transport({
                    command = "/bin/sh",
                    args = {
                        "-c",
                        'sleep 300 & echo "{\\"pid\\":$!}"; exec cat >/dev/null',
                    },
                }, {
                    on_state_change = function(s) _G.t.state = s end,
                    on_message = function(msg) _G.t.grandchild_pid = msg.pid end,
                    on_reconnect = function() end,
                })
                _G.transport:start()
                return vim.wait(2000, function()
                    return _G.t.grandchild_pid ~= nil
                end)
            ]])

            assert.is_true(got_pid)
            local grandchild_pid = child.lua_get([[_G.t.grandchild_pid]])
            assert.is_not_nil(grandchild_pid)
            assert.is_true(is_alive(grandchild_pid))

            child.lua([[ _G.transport:stop() ]])

            local died = wait_for_death(grandchild_pid, 1500)

            -- Best-effort cleanup if the test failed so we don't leak between
            -- runs.
            if not died then
                vim.fn.system({ "kill", "-9", tostring(grandchild_pid) })
            end

            assert.is_true(died)
        end
    )
end)

describe("reusing a transport after stop yields a fresh live child", function()
    local child

    before_each(function()
        child = MiniTest.new_child_neovim()
        child.restart({ "-i", "NONE", "-u", "NONE" })
        child.lua("vim.opt.rtp:prepend(...)", { vim.fn.getcwd() })
    end)

    after_each(function()
        child.stop()
    end)

    it(
        "can stop and start the same transport, yielding a fresh live child",
        function()
            -- The reconnect feature reuses one transport object: stop() kills the
            -- child and start() spawns a new one. stop() closes the process
            -- handle, which cancels the dead child's exit callback, so the killed
            -- child can never disturb the connection that replaced it.
            local result = child.lua([[
                local Transport = require("agentic.acp.acp_transport")
                _G.states = {}
                _G.reconnects = 0
                _G.transport = Transport.create_stdio_transport({
                    command = "/bin/cat",
                }, {
                    on_state_change = function(s)
                        table.insert(_G.states, s)
                    end,
                    on_message = function() end,
                    on_reconnect = function()
                        _G.reconnects = _G.reconnects + 1
                    end,
                })

                _G.transport:start()           -- child A
                local pid_a = _G.transport.pid
                _G.transport:stop()            -- kill A
                _G.transport:start()           -- child B, same transport object
                local pid_b = _G.transport.pid

                -- Let any stale callback from A fire before we assert.
                vim.wait(800)

                local function alive(pid)
                    vim.fn.system({ "kill", "-0", tostring(pid) })
                    return vim.v.shell_error == 0
                end

                return {
                    final_state = _G.states[#_G.states],
                    reconnects = _G.reconnects,
                    different_pid = pid_a ~= pid_b,
                    b_alive = alive(pid_b),
                }
            ]])

            assert.is_true(result.different_pid)
            assert.equal("connected", result.final_state)
            assert.equal(0, result.reconnects)
            assert.is_true(result.b_alive)

            child.lua([[ _G.transport:stop() ]])
        end
    )
end)

describe("decodes JSON lines without vim.NIL sentinels", function()
    local Transport = require("agentic.acp.acp_transport")

    it("decodes JSON null as nil, not vim.NIL", function()
        local ok, message = Transport.decode_line('{"a":null,"b":[],"c":{}}')
        --- @cast message any

        assert.is_true(ok)
        assert.is_nil(message.a)
        assert.is_table(message.b)
        assert.equal(type(message.c), "table")
    end)

    it("returns false on malformed JSON", function()
        local ok = Transport.decode_line("{not json")

        assert.is_false(ok)
    end)
end)
