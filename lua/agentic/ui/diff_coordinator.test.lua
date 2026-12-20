local assert = require("tests.helpers.assert")
local spy = require("tests.helpers.spy")
local Config = require("agentic.config")
local DiffPreview = require("agentic.ui.diff_preview")
local DiffCoordinator = require("agentic.ui.diff_coordinator")

describe("agentic.ui.DiffCoordinator", function()
    --- @type TestStub
    local show_diff_stub
    --- @type TestStub
    local clear_diff_stub
    --- @type TestStub
    local tabpage_stub
    local saved_enabled

    --- The tabpage the coordinator believes it owns.
    local OWNED_TAB = 7

    before_each(function()
        show_diff_stub = spy.stub(DiffPreview, "show_diff")
        clear_diff_stub = spy.stub(DiffPreview, "clear_diff")
        -- Current tab matches the owned one unless a case overrides it.
        tabpage_stub = spy.stub(vim.api, "nvim_get_current_tabpage")
        tabpage_stub:returns(OWNED_TAB)

        saved_enabled = Config.diff_preview.enabled
        Config.diff_preview.enabled = true
    end)

    after_each(function()
        show_diff_stub:revert()
        clear_diff_stub:revert()
        tabpage_stub:revert()
        Config.diff_preview.enabled = saved_enabled
    end)

    --- Build a coordinator whose message_writer holds the given blocks.
    --- @param blocks table<string, any>
    --- @param hidden boolean|nil When true the widget reports no visible tab
    local function make_coordinator(blocks, hidden)
        local widget = {
            buf_nrs = {},
            find_first_non_widget_window = function()
                return 1
            end,
            open_editor_window = function()
                return 1
            end,
            get_visible_tab_id = function()
                if hidden then
                    return nil
                end
                return OWNED_TAB
            end,
        }
        local message_writer = { tool_call_blocks = blocks }
        return DiffCoordinator:new(
            widget --[[@as any]],
            message_writer --[[@as any]]
        )
    end

    --- @return agentic.ui.MessageWriter.ToolCallBlock
    local function edit_block()
        return {
            tool_call_id = "t1",
            kind = "edit",
            file_path = "/tmp/a.lua",
            diffs = { { old = { "old" }, new = { "new" } } },
        } --[[@as any]]
    end

    describe("show", function()
        it("dispatches show_diff for a valid edit tracker", function()
            local c = make_coordinator({ t1 = edit_block() })

            c:show("t1")

            assert.spy(show_diff_stub).was.called(1)
            local opts = show_diff_stub.calls[1][1]
            assert.equal("/tmp/a.lua", opts.file_path)
            assert.equal("function", type(opts.get_winid))
        end)

        it("owns state independently per coordinator", function()
            local first = make_coordinator({ t1 = edit_block() })
            local second = make_coordinator({ t1 = edit_block() })

            first:show("t1")
            second:show("t1")

            local first_opts = show_diff_stub.calls[1][1]
            local second_opts = show_diff_stub.calls[2][1]
            assert.equal("table", type(first_opts.state))
            assert.is_true(first_opts.state ~= second_opts.state)
            assert.equal(OWNED_TAB, first_opts.tabpage)
        end)

        it("does nothing when diff_preview is disabled", function()
            Config.diff_preview.enabled = false
            local c = make_coordinator({ t1 = edit_block() })

            c:show("t1")

            assert.spy(show_diff_stub).was.called(0)
        end)

        it("does nothing when the widget is hidden", function()
            local c = make_coordinator({ t1 = edit_block() }, true)

            c:show("t1")

            assert.spy(show_diff_stub).was.called(0)
        end)

        it("renders when the widget is visible in a non-current tab", function()
            -- Defect: the old rule refused unless the widget's tab was current,
            -- so a background session never rendered its diff.
            tabpage_stub:returns(OWNED_TAB + 1)
            local c = make_coordinator({ t1 = edit_block() })

            c:show("t1")

            assert.spy(show_diff_stub).was.called(1)
        end)

        it("passes its own diff state to show_diff", function()
            local c1 = make_coordinator({ t1 = edit_block() })
            local c2 = make_coordinator({ t1 = edit_block() })

            c1:show("t1")
            c2:show("t1")

            local state1 = show_diff_stub.calls[1][1].state
            local state2 = show_diff_stub.calls[2][1].state
            assert.equal("table", type(state1))
            assert.is_true(state1 ~= state2)
        end)

        it("does nothing for a non-edit tracker", function()
            local block = edit_block()
            block.kind = "read"
            local c = make_coordinator({ t1 = block })

            c:show("t1")

            assert.spy(show_diff_stub).was.called(0)
        end)

        it("does nothing when the tracker has no diff", function()
            local block = edit_block()
            block.diffs = nil
            local c = make_coordinator({ t1 = block })

            c:show("t1")

            assert.spy(show_diff_stub).was.called(0)
        end)

        it("shows every diff with its own path", function()
            show_diff_stub:invokes(function()
                return true, true
            end)
            local block = edit_block()
            block.diffs = {
                {
                    path = "/tmp/one.lua",
                    old = { "one" },
                    new = { "ONE" },
                },
                {
                    path = "/tmp/two.lua",
                    old = { "two" },
                    new = { "TWO" },
                },
            }
            local c = make_coordinator({ t1 = block })

            c:show("t1")

            assert.spy(show_diff_stub).was.called(2)
            local first = show_diff_stub.calls[1][1]
            local second = show_diff_stub.calls[2][1]
            assert.equal("/tmp/one.lua", first.file_path)
            assert.equal("/tmp/two.lua", second.file_path)
            assert.equal(true, first.retire_existing)
            assert.equal(false, second.retire_existing)
        end)

        it(
            "keeps earlier previews for a second diff of the same path",
            function()
                show_diff_stub:invokes(function()
                    return true, true
                end)
                local block = edit_block()
                block.diffs = {
                    {
                        path = "/tmp/same.lua",
                        old = { "a" },
                        new = { "b" },
                    },
                    {
                        path = "/tmp/same.lua",
                        old = { "c" },
                        new = { "d" },
                    },
                }
                local c = make_coordinator({ t1 = block })

                c:show("t1")

                assert.spy(show_diff_stub).was.called(2)
                local first = show_diff_stub.calls[1][1]
                local second = show_diff_stub.calls[2][1]
                assert.is_false(first.keep_existing)
                assert.is_true(second.keep_existing)
                assert.is_true(first.retire_existing)
                assert.is_false(second.retire_existing)
            end
        )

        it("keeps retire_existing true until a diff actually shows", function()
            local calls = 0
            show_diff_stub:invokes(function()
                calls = calls + 1
                return calls > 1, calls > 1
            end)
            local block = edit_block()
            block.diffs = {
                {
                    path = "/tmp/first.lua",
                    old = { "a" },
                    new = { "b" },
                },
                {
                    path = "/tmp/second.lua",
                    old = { "c" },
                    new = { "d" },
                },
            }
            local c = make_coordinator({ t1 = block })

            c:show("t1")

            assert.spy(show_diff_stub).was.called(2)
            assert.is_true(show_diff_stub.calls[1][1].retire_existing)
            assert.is_true(show_diff_stub.calls[2][1].retire_existing)
        end)

        it(
            "does not count a split preview as retiring inline previews",
            function()
                local calls = 0
                show_diff_stub:invokes(function()
                    calls = calls + 1
                    if calls == 1 then
                        return true, false
                    end
                    return true, true
                end)
                local block = edit_block()
                block.diffs = {
                    {
                        path = "/tmp/first.lua",
                        old = { "a" },
                        new = { "b" },
                    },
                    {
                        path = "/tmp/second.lua",
                        old = { "c" },
                        new = { "d" },
                    },
                }
                local c = make_coordinator({ t1 = block })

                c:show("t1")

                assert.spy(show_diff_stub).was.called(2)
                assert.is_true(show_diff_stub.calls[2][1].retire_existing)
            end
        )

        it("does nothing for an unknown tool_call_id", function()
            local c = make_coordinator({})

            c:show("missing")

            assert.spy(show_diff_stub).was.called(0)
        end)
    end)

    describe("clear", function()
        it("dispatches clear_diff for a valid edit tracker", function()
            local c = make_coordinator({ t1 = edit_block() })

            c:clear("t1", true)

            assert.spy(clear_diff_stub).was.called(1)
            assert.equal("/tmp/a.lua", clear_diff_stub.calls[1][1])
            assert.equal(true, clear_diff_stub.calls[1][2])
            assert.equal(c.diff_state, clear_diff_stub.calls[1][3])
        end)

        it("clears every unique diff path", function()
            local block = edit_block()
            block.file_path = nil
            block.diffs = {
                {
                    path = "/tmp/one.lua",
                    old = { "one" },
                    new = { "ONE" },
                },
                {
                    path = "/tmp/two.lua",
                    old = { "two" },
                    new = { "TWO" },
                },
                {
                    path = "/tmp/one.lua",
                    old = { "one" },
                    new = { "ONE2" },
                },
            }
            local c = make_coordinator({ t1 = block })

            c:clear("t1", false)

            assert.spy(clear_diff_stub).was.called(2)
            assert.equal("/tmp/one.lua", clear_diff_stub.calls[1][1])
            assert.equal("/tmp/two.lua", clear_diff_stub.calls[2][1])
        end)

        it("clears only its own state", function()
            local first = make_coordinator({ t1 = edit_block() })
            local second = make_coordinator({ t1 = edit_block() })
            first.diff_state.preview_bufnr = 11
            second.diff_state.preview_bufnr = 22

            first:clear("t1")

            assert.equal(first.diff_state, clear_diff_stub.calls[1][3])
            assert.equal(22, second.diff_state.preview_bufnr)
        end)

        it("does nothing for an invalid tracker", function()
            local c = make_coordinator({})

            c:clear("missing", false)

            assert.spy(clear_diff_stub).was.called(0)
        end)
    end)
end)

-- Real widget and real DiffPreview: the stubbed suite above cannot show a diff
-- landing in the session's own tab without moving the cursor.
describe("agentic.ui.DiffCoordinator (real widget)", function()
    local ChatWidget = require("agentic.ui.chat_widget")
    local FileSystem = require("agentic.utils.file_system")
    local HunkNavigation = require("agentic.ui.hunk_navigation")

    local widget
    local coordinator
    local message_writer
    local file_path
    local saved_enabled
    local saved_layout
    --- @type table<integer, boolean>
    local baseline_tabs
    --- @type TestStub
    local schedule_stub

    local FILE_LINES = { "local x = 1", "print(x)", "" }

    before_each(function()
        baseline_tabs = {}
        for _, tabpage in ipairs(vim.api.nvim_list_tabpages()) do
            baseline_tabs[tabpage] = true
        end
        saved_enabled = Config.diff_preview.enabled
        saved_layout = Config.diff_preview.layout
        Config.diff_preview.enabled = true
        Config.diff_preview.layout = "inline"

        -- `show_diff` defers the first `navigate_next` via `vim.schedule`. Left
        -- queued it fires during a LATER case, after this one's tab and buffer
        -- are gone. Run inline: nothing escapes, and flushing in-process would
        -- pump mini.test's own queue (`references/async-tests.md`).
        schedule_stub = spy.stub(vim, "schedule")
        schedule_stub:invokes(function(callback)
            callback()
        end)

        file_path = vim.fn.tempname() .. ".lua"
        vim.fn.writefile(FILE_LINES, file_path)

        vim.cmd("tabnew")
        widget = ChatWidget:new(spy.new(function() end) --[[@as function]])

        message_writer = {
            tool_call_blocks = {
                t1 = {
                    tool_call_id = "t1",
                    kind = "edit",
                    file_path = file_path,
                    diffs = {
                        {
                            old = { "print(x)" },
                            new = { "print(x + 1)" },
                        },
                    },
                },
            },
        }
        coordinator = DiffCoordinator:new(widget, message_writer --[[@as any]])
    end)

    after_each(function()
        schedule_stub:revert()

        pcall(function()
            widget:destroy()
        end)
        widget = nil
        coordinator = nil

        for _, tabpage in ipairs(vim.api.nvim_list_tabpages()) do
            if not baseline_tabs[tabpage] then
                vim.cmd(
                    "tabclose! " .. vim.api.nvim_tabpage_get_number(tabpage)
                )
            end
        end

        local bufnr = vim.fn.bufnr(FileSystem.to_absolute_path(file_path))
        if bufnr ~= -1 then
            pcall(vim.api.nvim_buf_delete, bufnr, { force = true })
        end
        os.remove(file_path)

        Config.diff_preview.enabled = saved_enabled
        Config.diff_preview.layout = saved_layout
    end)

    --- @return integer|nil bufnr Buffer the coordinator armed a diff on
    local function armed_bufnr()
        return coordinator.diff_state.preview_bufnr
    end

    it("renders no diff and arms no state for a hidden widget", function()
        coordinator:show("t1")

        assert.is_nil(armed_bufnr())
    end)

    it("renders the diff when the widget is visible in this tab", function()
        widget:show({ focus_prompt = false })

        coordinator:show("t1")

        local bufnr = armed_bufnr()
        assert.is_not_nil(bufnr)
        ---@cast bufnr integer
        local marks = vim.api.nvim_buf_get_extmarks(
            bufnr,
            HunkNavigation.NS_DIFF,
            0,
            -1,
            {}
        )
        assert.is_true(#marks > 0)
    end)

    it("renders into the widget's tab without moving the cursor", function()
        widget:show({ focus_prompt = false })

        vim.cmd("tabnew")
        local other_tab = vim.api.nvim_get_current_tabpage()
        local other_win = vim.api.nvim_get_current_win()

        coordinator:show("t1")

        local bufnr = armed_bufnr()
        assert.is_not_nil(bufnr)
        ---@cast bufnr integer

        -- Q5 invariant: a background session paints its own tab and leaves
        -- the user where they were.
        assert.equal(other_tab, vim.api.nvim_get_current_tabpage())
        assert.equal(other_win, vim.api.nvim_get_current_win())

        for _, winid in ipairs(vim.fn.win_findbuf(bufnr)) do
            assert.is_not.equal(other_tab, vim.api.nvim_win_get_tabpage(winid))
        end
    end)

    it("tracks a preview for every diff in one tool call", function()
        local second_path = vim.fn.tempname() .. ".lua"
        vim.fn.writefile(FILE_LINES, second_path)
        widget:show({ focus_prompt = false })
        local tracker = message_writer.tool_call_blocks.t1
        tracker.diffs = {
            {
                old = { "print(x)" },
                new = { "print(x + 1)" },
            },
            {
                path = second_path,
                old = { "print(x)" },
                new = { "print(x + 2)" },
            },
        }

        coordinator:show("t1")

        local previews = coordinator.diff_state.preview_bufnrs or {}
        local first_bufnr = vim.fn.bufnr(FileSystem.to_absolute_path(file_path))
        local second_bufnr =
            vim.fn.bufnr(FileSystem.to_absolute_path(second_path))
        assert.is_not_nil(previews[first_bufnr])
        assert.is_not_nil(previews[second_bufnr])
        assert.is_not.equal(previews[first_bufnr], previews[second_bufnr])

        os.remove(second_path)
        local deleted =
            pcall(vim.api.nvim_buf_delete, second_bufnr, { force = true })
        assert.is_true(deleted)
    end)

    it("clears only the calling coordinator's state", function()
        widget:show({ focus_prompt = false })
        coordinator:show("t1")
        assert.is_not_nil(armed_bufnr())

        local other = DiffCoordinator:new(widget, {
            tool_call_blocks = {},
        } --[[@as any]])
        other.diff_state.preview_bufnr = 999

        coordinator:clear("t1")

        assert.is_nil(armed_bufnr())
        assert.equal(999, other.diff_state.preview_bufnr)
    end)
end)
