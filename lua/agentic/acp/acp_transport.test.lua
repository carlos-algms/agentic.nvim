local MiniTest = require("mini.test")
local assert = require("tests.helpers.assert")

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

    it("reaps the stopped child before returning", function()
        local pid = child.lua([[
            local Transport = require("agentic.acp.acp_transport")
            _G.reconnected = false
            _G.transport = Transport.create_stdio_transport({
                command = "/bin/cat",
                enable_reconnect = true,
            }, {
                on_state_change = function() end,
                on_message = function() end,
                on_reconnect = function() _G.reconnected = true end,
            })
            _G.transport:start()
            return _G.transport.pid
        ]])
        assert.is_not_nil(pid)
        assert.is_true(is_alive(pid))

        child.lua([[ _G.transport:stop() ]])

        assert.is_false(is_alive(pid))
        vim.uv.sleep(2100)
        assert.is_false(child.lua_get([[_G.reconnected]]))
        child.lua([[ _G.transport:stop() ]])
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
