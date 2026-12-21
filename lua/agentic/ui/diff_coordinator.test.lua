local assert = require("tests.helpers.assert")
local spy = require("tests.helpers.spy")
local Config = require("agentic.config")
local DiffPreview = require("agentic.ui.diff_preview")
local DiffCoordinator = require("agentic.ui.diff_coordinator")
local Logger = require("agentic.utils.logger")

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

        it(
            "previews latest provider state instead of frozen render data",
            function()
                local block = edit_block()
                block.file_path = "/tmp/rendered.lua"
                block.diffs = {
                    {
                        path = "/tmp/rendered.lua",
                        old = { "old" },
                        new = { "new" },
                    },
                }
                block.latest_file_path = "/tmp/latest.lua"
                block.latest_diffs = {
                    {
                        path = "/tmp/latest.lua",
                        old = { "a" },
                        new = { "b" },
                    },
                }
                block.latest_paths = { "/tmp/latest.lua" }
                local c = make_coordinator({ t1 = block })

                c:show("t1")

                assert.spy(show_diff_stub).was.called(1)
                local opts = show_diff_stub.calls[1][1]
                assert.equal("/tmp/latest.lua", opts.file_path)
                assert.equal("/tmp/latest.lua", opts.diff.path)
            end
        )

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

        it("merges same-file diffs into the first diff's preview", function()
            local block = edit_block()
            block.diffs = {
                {
                    path = "/tmp/one.lua",
                    old = { "first" },
                    new = { "FIRST" },
                },
                {
                    path = "/tmp/two.lua",
                    old = { "other" },
                    new = { "OTHER" },
                },
                {
                    path = "/tmp/one.lua",
                    old = { "second" },
                    new = { "SECOND" },
                },
            }
            show_diff_stub:returns(true)
            local c = make_coordinator({ t1 = block })

            c:show("t1")

            assert.spy(show_diff_stub).was.called(2)
            local first = show_diff_stub.calls[1][1]
            local second = show_diff_stub.calls[2][1]
            assert.equal("/tmp/one.lua", first.file_path)
            assert.equal("/tmp/one.lua", second.file_path)
            assert.equal("first", first.diff.old[1])
            assert.equal("second", second.diff.old[1])
            assert.is_false(first.append)
            assert.is_true(second.append)
        end)

        it(
            "stops after a thrown hunk while keeping the earlier preview",
            function()
                local block = edit_block()
                block.diffs = {
                    { path = "/tmp/a.lua", old = { "one" }, new = { "ONE" } },
                    { path = "/tmp/a.lua", old = { "two" }, new = { "TWO" } },
                    {
                        path = "/tmp/a.lua",
                        old = { "three" },
                        new = { "THREE" },
                    },
                }
                local attempts = 0
                show_diff_stub:invokes(function()
                    attempts = attempts + 1
                    if attempts == 2 then
                        error("preview exploded")
                    end
                    return true
                end)
                local notify_stub = spy.stub(Logger, "notify")
                local c = make_coordinator({ t1 = block })

                c:show("t1")
                notify_stub:revert()

                assert.spy(show_diff_stub).was.called(2)
                assert.equal("/tmp/a.lua", c:get_displayed_path("t1"))
                assert.spy(notify_stub).was.called(1)
                local message = tostring(notify_stub.calls[1][1])
                assert.is_true(
                    message:find("Failed to show diff preview", 1, true) ~= nil
                )
            end
        )

        it("skips empty diff entries", function()
            local block = edit_block()
            block.diffs = {
                { path = "/tmp/one.lua", old = {}, new = {} },
                { path = "/tmp/one.lua", old = { "a" }, new = { "b" } },
            }
            show_diff_stub:returns(true)
            local c = make_coordinator({ t1 = block })

            c:show("t1")

            assert.spy(show_diff_stub).was.called(1)
            assert.equal("/tmp/one.lua", c:get_displayed_path("t1"))
        end)

        it(
            "does not open a later hunk alone when the first hunk fails",
            function()
                local block = edit_block()
                block.diffs = {
                    {
                        path = "/tmp/one.lua",
                        old = { "missing" },
                        new = { "b" },
                    },
                    { path = "/tmp/one.lua", old = { "a" }, new = { "c" } },
                }
                show_diff_stub:invokes(function()
                    return false
                end)
                local c = make_coordinator({ t1 = block })

                c:show("t1")

                assert.spy(show_diff_stub).was.called(1)
                assert.is_nil(c:get_displayed_path("t1"))
            end
        )

        it("does nothing for an unknown tool_call_id", function()
            local c = make_coordinator({})

            c:show("missing")

            assert.spy(show_diff_stub).was.called(0)
        end)
    end)

    describe("clear", function()
        it("dispatches clear_diff for a displayed edit tracker", function()
            local c = make_coordinator({ t1 = edit_block() })
            show_diff_stub:returns(true)
            c:show("t1")

            c:clear("t1", true)

            assert.spy(clear_diff_stub).was.called(1)
            assert.equal("/tmp/a.lua", clear_diff_stub.calls[1][1])
            assert.equal(true, clear_diff_stub.calls[1][2])
            assert.equal(c.diff_state, clear_diff_stub.calls[1][3])
        end)

        it("clears only the previewed first diff path", function()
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
            show_diff_stub:returns(true)
            c:show("t1")

            c:clear("t1", false)

            assert.spy(clear_diff_stub).was.called(1)
            assert.equal("/tmp/one.lua", clear_diff_stub.calls[1][1])
        end)

        it("clears only its own state", function()
            local first = make_coordinator({ t1 = edit_block() })
            local second = make_coordinator({ t1 = edit_block() })
            first.diff_state.preview_bufnr = 11
            second.diff_state.preview_bufnr = 22
            show_diff_stub:returns(true)
            first:show("t1")

            first:clear("t1")

            assert.equal(first.diff_state, clear_diff_stub.calls[1][3])
            assert.equal(22, second.diff_state.preview_bufnr)
        end)

        it("does nothing for an invalid tracker", function()
            local c = make_coordinator({})

            c:clear("missing", false)

            assert.spy(clear_diff_stub).was.called(0)
        end)

        it("does not clear a successor preview", function()
            local c = make_coordinator({
                t1 = edit_block(),
                t2 = edit_block(),
            })
            show_diff_stub:invokes(function(opts)
                opts.state.preview_tool_call_id = opts.tool_call_id
                return true
            end)
            c:show("t1")
            c:show("t2")

            c:clear("t1", false)
            assert.spy(clear_diff_stub).was.called(0)

            c:clear("t2", false)
            assert.spy(clear_diff_stub).was.called(1)
        end)

        it(
            "keeps the displayed path for completion cleanup until forgot",
            function()
                local c = make_coordinator({ t1 = edit_block() })
                show_diff_stub:returns(true)

                c:show("t1")
                c:clear("t1", false)

                assert.equal("/tmp/a.lua", c:get_displayed_path("t1"))
                c:forget("t1")
                assert.is_nil(c:get_displayed_path("t1"))
            end
        )

        it(
            "clears the displayed path after later updates retarget the preview",
            function()
                local block = edit_block()
                block.file_path = "/tmp/rendered.lua"
                block.diffs = {
                    {
                        path = "/tmp/rendered.lua",
                        old = { "old" },
                        new = { "new" },
                    },
                }
                block.latest_file_path = "/tmp/displayed.lua"
                block.latest_diffs = {
                    {
                        path = "/tmp/displayed.lua",
                        old = { "a" },
                        new = { "b" },
                    },
                }
                local c = make_coordinator({ t1 = block })
                show_diff_stub:returns(true)

                c:show("t1")
                block.latest_file_path = "/tmp/later.lua"
                block.latest_diffs = {
                    {
                        path = "/tmp/later.lua",
                        old = { "c" },
                        new = { "d" },
                    },
                }
                c:clear("t1", false)

                assert.spy(clear_diff_stub).was.called(1)
                assert.equal("/tmp/displayed.lua", clear_diff_stub.calls[1][1])
            end
        )

        it("does not clear when this tool call displayed nothing", function()
            local block = edit_block()
            local c = make_coordinator({ t1 = block })
            show_diff_stub:returns(false)

            c:show("t1")
            c:clear("t1", false)

            assert.spy(clear_diff_stub).was.called(0)
        end)

        it(
            "clears the displayed path after rendered diffs are emptied",
            function()
                local block = edit_block()
                local c = make_coordinator({ t1 = block })
                show_diff_stub:returns(true)

                c:show("t1")
                block.diffs = {}
                c:clear("t1", false)

                assert.spy(clear_diff_stub).was.called(1)
                assert.equal("/tmp/a.lua", clear_diff_stub.calls[1][1])
            end
        )
    end)
end)

-- Real widget and real DiffPreview: the stubbed suite above cannot show a diff
-- landing in the session's own tab without moving the cursor.
describe("agentic.ui.DiffCoordinator (real widget)", function()
    local ACPClient = require("agentic.acp.acp_client")
    local ChatWidget = require("agentic.ui.chat_widget")
    local FileSystem = require("agentic.utils.file_system")
    local HunkNavigation = require("agentic.ui.hunk_navigation")
    local MessageWriter = require("agentic.ui.message_writer")

    local widget
    local coordinator
    local message_writer
    --- @type agentic.ui.MessageWriter|nil
    local sidebar_writer
    local file_path
    local saved_enabled
    local saved_layout
    --- @type table<integer, boolean>
    local baseline_tabs
    --- @type table<integer, boolean>
    local baseline_bufs
    --- @type string[]
    local extra_files
    --- @type TestStub
    local schedule_stub

    local FILE_LINES = { "local x = 1", "print(x)", "" }

    before_each(function()
        baseline_tabs = {}
        for _, tabpage in ipairs(vim.api.nvim_list_tabpages()) do
            baseline_tabs[tabpage] = true
        end
        baseline_bufs = {}
        for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
            baseline_bufs[bufnr] = true
        end
        extra_files = {}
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
        if sidebar_writer then
            sidebar_writer:destroy()
            sidebar_writer = nil
        end

        local cleanup_errors = {}
        local destroy_ok, destroy_err = pcall(function()
            widget:destroy()
        end)
        if not destroy_ok then
            cleanup_errors[#cleanup_errors + 1] = tostring(destroy_err)
        end
        widget = nil
        coordinator = nil

        for _, tabpage in ipairs(vim.api.nvim_list_tabpages()) do
            if not baseline_tabs[tabpage] then
                vim.cmd(
                    "tabclose! " .. vim.api.nvim_tabpage_get_number(tabpage)
                )
            end
        end

        for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
            if
                not baseline_bufs[bufnr]
                and vim.api.nvim_buf_is_valid(bufnr)
            then
                local delete_ok, delete_err =
                    pcall(vim.api.nvim_buf_delete, bufnr, { force = true })
                if not delete_ok then
                    cleanup_errors[#cleanup_errors + 1] = tostring(delete_err)
                end
            end
        end
        os.remove(file_path)
        for _, path in ipairs(extra_files) do
            os.remove(path)
        end

        Config.diff_preview.enabled = saved_enabled
        Config.diff_preview.layout = saved_layout
        assert.same({}, cleanup_errors)
    end)

    --- @return integer|nil bufnr Buffer the coordinator armed a diff on
    local function armed_bufnr()
        return coordinator.diff_state.preview_bufnr
    end

    --- @param update agentic.acp.ToolCallBase
    --- @return agentic.ui.MessageWriter.ToolCallBlock message
    local function build_acp_message(update)
        local client = setmetatable({}, { __index = ACPClient })
        --[[@as agentic.acp.ACPClient]]
        ---@diagnostic disable-next-line: invisible
        return client:__build_tool_call_message(update)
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

    it(
        "reaches the final hunk after repeated empty full replacements in split layout",
        function()
            Config.diff_preview.layout = "split"
            widget:show({ focus_prompt = false })
            message_writer.tool_call_blocks.t1.diffs = {
                {
                    path = file_path,
                    old = { "local x = 1" },
                    new = { "local x = 2" },
                },
                { path = file_path, old = {}, new = {} },
                { path = file_path, old = {}, new = {} },
                {
                    path = file_path,
                    old = {},
                    new = { "local x = 3" },
                },
            }

            coordinator:show("t1")

            local abs_path = FileSystem.to_absolute_path(file_path)
            local split = coordinator.diff_state.split_state
                and coordinator.diff_state.split_state[abs_path]
            assert.is_not_nil(split)
            if split then
                assert.same(
                    { "local x = 3" },
                    vim.api.nvim_buf_get_lines(split.new_bufnr, 0, -1, false)
                )
            end
            assert.equal(file_path, coordinator:get_displayed_path("t1"))
        end
    )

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

    it("merges same-file diffs for the first path only", function()
        local second_path = vim.fn.tempname() .. ".lua"
        vim.fn.writefile(FILE_LINES, second_path)
        extra_files[#extra_files + 1] = second_path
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
            {
                old = { "local x = 1" },
                new = { "local x = 2" },
            },
        }

        coordinator:show("t1")

        local first_bufnr = vim.fn.bufnr(FileSystem.to_absolute_path(file_path))
        assert.equal(first_bufnr, armed_bufnr())
        assert.equal(-1, vim.fn.bufnr(FileSystem.to_absolute_path(second_path)))
        local marks = vim.api.nvim_buf_get_extmarks(
            first_bufnr,
            HunkNavigation.NS_DIFF,
            0,
            -1,
            { details = true }
        )
        local virt_line_count = 0
        for _, mark in ipairs(marks) do
            if mark[4].virt_lines then
                virt_line_count = virt_line_count + #mark[4].virt_lines
            end
        end
        assert.equal(2, virt_line_count)
    end)

    it("keeps a successor split when an earlier call clears", function()
        Config.diff_preview.layout = "split"
        vim.fn.writefile(FILE_LINES, file_path)
        widget:show({ focus_prompt = false })
        message_writer.tool_call_blocks.t1.diffs = {
            { old = { "print(x)" }, new = { "print(x + 1)" } },
        }
        message_writer.tool_call_blocks.t2 = {
            tool_call_id = "t2",
            kind = "edit",
            file_path = file_path,
            diffs = {
                { old = { "print(x)" }, new = { "print(x + 2)" } },
            },
        }

        coordinator:show("t1")
        local abs_path = FileSystem.to_absolute_path(file_path)
        local first_split = coordinator.diff_state.split_state
            and coordinator.diff_state.split_state[abs_path]
        assert.is_not_nil(first_split)

        coordinator:show("t2")
        local second_split = coordinator.diff_state.split_state
            and coordinator.diff_state.split_state[abs_path]
        assert.is_not_nil(second_split)
        local second_bufnr = second_split and second_split.new_bufnr

        coordinator:clear("t1", false)
        local kept_split = coordinator.diff_state.split_state
            and coordinator.diff_state.split_state[abs_path]
        assert.is_not_nil(kept_split)
        assert.equal("t2", kept_split and kept_split.tool_call_id)
        assert.equal(second_bufnr, kept_split and kept_split.new_bufnr)
        assert.is_true(
            second_bufnr ~= nil and vim.api.nvim_buf_is_valid(second_bufnr)
        )

        coordinator:clear("t2", false)
        assert.is_nil(coordinator.diff_state.split_state)
    end)

    it("clears a split while another call owns an inline suggestion", function()
        Config.diff_preview.layout = "split"
        vim.fn.writefile(FILE_LINES, file_path)
        widget:show({ focus_prompt = false })
        local suggestion_path = vim.fn.tempname() .. ".lua"
        extra_files[#extra_files + 1] = suggestion_path
        message_writer.tool_call_blocks.t1.diffs = {
            { old = { "print(x)" }, new = { "print(x + 1)" } },
        }
        message_writer.tool_call_blocks.t2 = {
            tool_call_id = "t2",
            kind = "edit",
            file_path = suggestion_path,
            diffs = { { old = {}, new = { "hello" } } },
        }

        coordinator:show("t1")
        local abs_path = FileSystem.to_absolute_path(file_path)
        assert.is_not_nil(
            coordinator.diff_state.split_state
                and coordinator.diff_state.split_state[abs_path]
        )

        coordinator:show("t2")
        local suggestion_bufnr = coordinator.diff_state.preview_bufnr
        assert.is_not_nil(suggestion_bufnr)
        assert.equal("t2", coordinator.diff_state.preview_tool_call_id)

        coordinator:clear("t1", false)

        assert.is_nil(
            coordinator.diff_state.split_state
                and coordinator.diff_state.split_state[abs_path]
        )
        assert.equal(suggestion_bufnr, coordinator.diff_state.preview_bufnr)
        assert.equal("t2", coordinator.diff_state.preview_tool_call_id)
        assert.is_true(
            suggestion_bufnr ~= nil
                and vim.api.nvim_buf_is_valid(suggestion_bufnr)
        )
    end)

    it("previews only the first file's diffs in split layout", function()
        Config.diff_preview.layout = "split"
        local second_path = vim.fn.tempname() .. ".lua"
        vim.fn.writefile(FILE_LINES, second_path)
        extra_files[#extra_files + 1] = second_path
        vim.fn.writefile({ "local x = 1", "print(x)" }, file_path)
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
                new = { "print(x + 3)" },
            },
            {
                old = { "local x = 1" },
                new = { "local x = 2" },
            },
        }

        coordinator:show("t1")

        local abs_first = FileSystem.to_absolute_path(file_path)
        local abs_second = FileSystem.to_absolute_path(second_path)
        local split_state = coordinator.diff_state.split_state
        assert.is_not_nil(split_state)
        assert.is_not_nil(split_state and split_state[abs_first])
        assert.is_nil(split_state and split_state[abs_second])
        assert.equal(-1, vim.fn.bufnr(abs_second))

        local first_split = split_state and split_state[abs_first]
        assert.is_not_nil(first_split)
        if first_split then
            local lines =
                vim.api.nvim_buf_get_lines(first_split.new_bufnr, 0, -1, false)
            assert.same({ "local x = 2", "print(x + 1)" }, lines)
        end
    end)

    it(
        "retires a split without inline fallback when composition restores original",
        function()
            Config.diff_preview.layout = "split"
            local target_path = vim.fn.tempname() .. ".lua"
            vim.fn.writefile({ "a", "b" }, target_path)
            extra_files[#extra_files + 1] = target_path
            widget:show({ focus_prompt = false })
            local tracker = message_writer.tool_call_blocks.t1
            tracker.file_path = target_path
            tracker.latest_file_path = target_path
            tracker.diffs = {
                { old = { "a" }, new = { "b" } },
                { old = { "b" }, new = { "a" } },
            }
            tracker.latest_diffs = tracker.diffs

            coordinator:show("t1")

            assert.is_nil(coordinator.diff_state.split_state)
            assert.is_nil(coordinator.diff_state.preview_bufnr)
            assert.is_nil(coordinator:get_displayed_path("t1"))
            local bufnr = vim.fn.bufnr(FileSystem.to_absolute_path(target_path))
            if bufnr ~= -1 then
                local marks = vim.api.nvim_buf_get_extmarks(
                    bufnr,
                    HunkNavigation.NS_DIFF,
                    0,
                    -1,
                    {}
                )
                assert.same({}, marks)
            end
        end
    )

    for _, layout in ipairs({ "inline", "split" }) do
        it(
            "keeps an empty replacement deletion preview in "
                .. layout
                .. " layout",
            function()
                Config.diff_preview.layout = layout
                widget:show({ focus_prompt = false })
                local tracker = message_writer.tool_call_blocks.t1
                tracker.diffs = {
                    { path = file_path, old = {}, new = {} },
                }
                tracker.latest_diffs = tracker.diffs

                coordinator:show("t1")

                assert.equal(file_path, coordinator:get_displayed_path("t1"))
                if layout == "split" then
                    local abs_path = FileSystem.to_absolute_path(file_path)
                    assert.is_not_nil(
                        coordinator.diff_state.split_state
                            and coordinator.diff_state.split_state[abs_path]
                    )
                else
                    assert.is_not_nil(coordinator.diff_state.preview_bufnr)
                end
            end
        )

        it(
            "continues same-file composition after an intermediate retirement in "
                .. layout
                .. " layout",
            function()
                Config.diff_preview.layout = layout
                local target_path = vim.fn.tempname() .. ".lua"
                vim.fn.writefile({ "a", "b" }, target_path)
                extra_files[#extra_files + 1] = target_path
                widget:show({ focus_prompt = false })
                local tracker = message_writer.tool_call_blocks.t1
                tracker.file_path = target_path
                tracker.latest_file_path = target_path
                tracker.diffs = {
                    { old = { "a" }, new = { "b" } },
                    { old = { "b" }, new = { "a" } },
                    { old = { "a" }, new = { "c" } },
                }
                tracker.latest_diffs = tracker.diffs

                coordinator:show("t1")

                local lines
                if layout == "split" then
                    local abs_path = FileSystem.to_absolute_path(target_path)
                    local split = coordinator.diff_state.split_state
                        and coordinator.diff_state.split_state[abs_path]
                    assert.is_not_nil(split)
                    if split then
                        lines = vim.api.nvim_buf_get_lines(
                            split.new_bufnr,
                            0,
                            -1,
                            false
                        )
                    end
                else
                    lines = coordinator.diff_state.preview_lines
                end
                assert.same({ "c", "b" }, lines)
                assert.equal(target_path, coordinator:get_displayed_path("t1"))
            end
        )
    end

    it(
        "does not clear another tool call's preview on terminal cleanup",
        function()
            local second_path = vim.fn.tempname() .. ".lua"
            vim.fn.writefile(FILE_LINES, second_path)
            extra_files[#extra_files + 1] = second_path
            widget:show({ focus_prompt = false })
            local tracker = message_writer.tool_call_blocks.t1
            tracker.diffs = {
                {
                    old = { "print(x)" },
                    new = { "print(x + 1)" },
                },
            }
            coordinator:show("t1")
            message_writer.tool_call_blocks.t2 = {
                tool_call_id = "t2",
                kind = "edit",
                file_path = second_path,
                diffs = {
                    {
                        old = { "print(x)" },
                        new = { "print(x + 2)" },
                    },
                },
            }
            coordinator:show("t2")
            local bufnr = armed_bufnr()
            assert.is_not_nil(bufnr)
            ---@cast bufnr integer
            local marks_before = vim.api.nvim_buf_get_extmarks(
                bufnr,
                HunkNavigation.NS_DIFF,
                0,
                -1,
                { details = true }
            )

            coordinator:clear("t1")

            assert.equal(bufnr, armed_bufnr())
            assert.same(
                marks_before,
                vim.api.nvim_buf_get_extmarks(
                    bufnr,
                    HunkNavigation.NS_DIFF,
                    0,
                    -1,
                    { details = true }
                )
            )
        end
    )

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

    for _, layout in ipairs({ "inline", "split" }) do
        it(
            "renders every diff from one permission request in "
                .. layout
                .. " layout",
            function()
                Config.diff_preview.layout = layout
                widget:show({ focus_prompt = false })

                vim.fn.writefile({
                    "section one line one",
                    "section one line two",
                    "",
                    "middle one",
                    "middle two",
                    "",
                    "section two line one",
                    "section two line two",
                    "",
                    "tail one",
                    "tail two",
                    "",
                    "section three line one",
                    "section three line two",
                }, file_path)

                local second_path = vim.fn.tempname() .. ".lua"
                vim.fn.writefile({ "other old" }, second_path)
                extra_files[#extra_files + 1] = second_path

                local tool_call_id = "tc-permission-multi-diff"
                local diffs = {
                    {
                        type = "diff",
                        path = file_path,
                        oldText = "section one line one\nsection one line two\n",
                        newText = "SECTION ONE LINE ONE\nSECTION ONE LINE TWO\n",
                    },
                    {
                        type = "diff",
                        path = file_path,
                        oldText = "section two line one\nsection two line two\n",
                        newText = "SECTION TWO LINE ONE\nSECTION TWO LINE TWO\n",
                    },
                    {
                        type = "diff",
                        path = file_path,
                        oldText = "section three line one\nsection three line two\n",
                        newText = "SECTION THREE LINE ONE\nSECTION THREE LINE TWO\n",
                    },
                    {
                        type = "diff",
                        path = second_path,
                        oldText = "other old\n",
                        newText = "OTHER NEW\n",
                    },
                }
                local function make_update(content)
                    return build_acp_message({
                        toolCallId = tool_call_id,
                        kind = "edit",
                        title = "Edit files",
                        status = "pending",
                        content = vim.deepcopy(content or diffs),
                    })
                end

                sidebar_writer = MessageWriter:new(widget.buf_nrs.chat)
                sidebar_writer:set_provider_name("Test")
                sidebar_writer:write_tool_call_block(build_acp_message({
                    toolCallId = tool_call_id,
                    kind = "edit",
                    title = "Edit files",
                    status = "pending",
                    content = {
                        {
                            type = "content",
                            content = { type = "text", text = "Edit files" },
                        },
                    },
                }))
                sidebar_writer:update_tool_call_block(make_update({ diffs[1] }))
                sidebar_writer:update_tool_call_block(make_update(), {
                    refresh_diff_scope = true,
                })
                coordinator = DiffCoordinator:new(widget, sidebar_writer)
                coordinator:show(tool_call_id)

                local chat_text = table.concat(
                    vim.api.nvim_buf_get_lines(
                        widget.buf_nrs.chat,
                        0,
                        -1,
                        false
                    ),
                    "\n"
                )
                assert.truthy(chat_text:find("SECTION ONE LINE ONE", 1, true))
                assert.truthy(chat_text:find("SECTION TWO LINE ONE", 1, true))
                assert.truthy(chat_text:find("SECTION THREE LINE ONE", 1, true))
                assert.truthy(chat_text:find("OTHER NEW", 1, true))

                local abs_first = FileSystem.to_absolute_path(file_path)
                local abs_second = FileSystem.to_absolute_path(second_path)

                if layout == "inline" then
                    local preview_bufnr = coordinator.diff_state.preview_bufnr
                    assert.is_not_nil(preview_bufnr)
                    if preview_bufnr then
                        assert.equal(
                            vim.uv.fs_realpath(abs_first),
                            vim.uv.fs_realpath(
                                vim.api.nvim_buf_get_name(preview_bufnr)
                            )
                        )
                        local marks = vim.api.nvim_buf_get_extmarks(
                            preview_bufnr,
                            HunkNavigation.NS_DIFF,
                            0,
                            -1,
                            { details = true }
                        )
                        local rendered = {}
                        for _, mark in ipairs(marks) do
                            local virt_lines = mark[4].virt_lines
                            if virt_lines then
                                for _, chunks in ipairs(virt_lines) do
                                    local parts = {}
                                    for _, chunk in ipairs(chunks) do
                                        parts[#parts + 1] = chunk[1]
                                    end
                                    rendered[#rendered + 1] =
                                        table.concat(parts)
                                end
                            end
                        end
                        local rendered_text = table.concat(rendered, "\n")
                        assert.truthy(
                            rendered_text:find("SECTION ONE LINE ONE", 1, true)
                        )
                        assert.truthy(
                            rendered_text:find("SECTION TWO LINE ONE", 1, true)
                        )
                        assert.truthy(
                            rendered_text:find(
                                "SECTION THREE LINE ONE",
                                1,
                                true
                            )
                        )
                        assert.is_nil(rendered_text:find("OTHER NEW", 1, true))
                    end
                else
                    local split = coordinator.diff_state.split_state
                        and coordinator.diff_state.split_state[abs_first]
                    assert.is_not_nil(split)
                    if split then
                        local split_text = table.concat(
                            vim.api.nvim_buf_get_lines(
                                split.new_bufnr,
                                0,
                                -1,
                                false
                            ),
                            "\n"
                        )
                        assert.truthy(
                            split_text:find("SECTION ONE LINE ONE", 1, true)
                        )
                        assert.truthy(
                            split_text:find("SECTION TWO LINE ONE", 1, true)
                        )
                        assert.truthy(
                            split_text:find("SECTION THREE LINE ONE", 1, true)
                        )
                        assert.is_nil(split_text:find("OTHER NEW", 1, true))
                    end
                    assert.is_nil(
                        coordinator.diff_state.split_state
                            and coordinator.diff_state.split_state[abs_second]
                    )
                end
                assert.equal(-1, vim.fn.bufnr(abs_second))
            end
        )
    end
end)
