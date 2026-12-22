local assert = require("tests.helpers.assert")
local spy = require("tests.helpers.spy")

describe("agentic.ui.ConfigOptionsModal", function()
    --- @type agentic.ui.ConfigOptionsModal
    local ConfigOptionsModal

    --- @type integer
    local bufnr
    --- @type integer
    local winid
    --- @type any
    local config_options
    --- @type agentic.ui.ConfigOptionsModal
    local modal
    --- @type TestSpy
    local handle_change_spy
    --- @type TestSpy
    local show_selector_spy
    --- @type TestStub|nil
    local schedule_stub
    local session_id

    local select_icon = string.char(0xef, 0x81, 0xb8)

    local function open_modal()
        modal = ConfigOptionsModal:new({
            get_options = function()
                return config_options.options
            end,
            is_session_active = function()
                return session_id == "sess-1"
            end,
            handle_change = function(id, value, on_done)
                handle_change_spy(id, value, on_done)
            end,
            show_selector = function(option, prompt, callback)
                return show_selector_spy(option, prompt, callback)
            end,
        })
        modal:open()
        bufnr = vim.api.nvim_get_current_buf()
        winid = vim.api.nvim_get_current_win()
    end

    --- @param line integer
    local function press_enter(line)
        vim.api.nvim_win_set_cursor(winid, { line, 0 })
        vim.api.nvim_buf_call(bufnr, function()
            local mapping = vim.fn.maparg("<CR>", "n", false, true)
            mapping.callback()
        end)
    end

    local function cursor_line()
        return vim.api.nvim_win_get_cursor(winid)[1]
    end

    local function get_lines()
        return vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    end

    --- @return table<integer, string[]> virt_lines 0-indexed anchor row ->
    --- virtual line texts
    local function virt_lines()
        local ns = vim.api.nvim_get_namespaces()["agentic_config_options"]
        local marks =
            vim.api.nvim_buf_get_extmarks(bufnr, ns, 0, -1, { details = true })
        local result = {}
        for _, mark in ipairs(marks) do
            local texts = {}
            for _, chunks in ipairs(mark[4].virt_lines or {}) do
                texts[#texts + 1] = chunks[1][1]
            end
            result[mark[2]] = texts
        end
        return result
    end

    --- @param key string
    local function normal_key(key)
        vim.api.nvim_win_call(winid, function()
            vim.cmd("normal! " .. key)
        end)
    end

    before_each(function()
        package.loaded["agentic.ui.config_options_modal"] = nil
        ConfigOptionsModal = require("agentic.ui.config_options_modal")

        session_id = "sess-1"
        handle_change_spy = spy.new()
        show_selector_spy = spy.new(function()
            return true
        end)
        config_options = {
            options = {
                {
                    id = "model",
                    type = "select",
                    currentValue = "opus",
                    name = "Model",
                    description = "Model to use",
                    options = {
                        { value = "opus", name = "Opus" },
                        { value = "sonnet", name = "Sonnet" },
                    },
                },
                {
                    id = "fast",
                    type = "boolean",
                    currentValue = false,
                    name = "Fast mode",
                },
            },
        }
    end)

    after_each(function()
        if schedule_stub then
            schedule_stub:revert()
            schedule_stub = nil
        end
        if winid and vim.api.nvim_win_is_valid(winid) then
            vim.api.nvim_win_close(winid, true)
        end
        if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
            vim.api.nvim_buf_delete(bufnr, { force = true })
        end
    end)

    describe("renders option rows and description virtual lines", function()
        it("renders only option rows as real buffer lines", function()
            open_modal()

            assert.same(get_lines(), {
                "Model:      " .. select_icon .. " Opus",
                "Fast mode:  [ ]",
            })
            assert.is_false(vim.bo[bufnr].modifiable)
        end)

        it("renders descriptions and separators as virtual lines", function()
            open_modal()

            assert.same(virt_lines(), {
                [0] = { "Model to use", "" },
            })
            -- Two real rows plus two virtual rows must fit the window.
            assert.equal(vim.api.nvim_win_get_height(winid), 4)
        end)

        it("highlights description virtual lines as Comment", function()
            open_modal()

            local ns = vim.api.nvim_get_namespaces()["agentic_config_options"]
            local mark = vim.api.nvim_buf_get_extmarks(
                bufnr,
                ns,
                0,
                -1,
                { details = true }
            )[1]
            local chunks = mark[4].virt_lines[1]

            assert.same(chunks, { { "Model to use", "Comment" } })
        end)
    end)

    describe("navigates option rows without wrapping", function()
        it("moves j/k across option rows with builtin motions", function()
            open_modal()

            normal_key("j")
            press_enter(cursor_line())
            assert.equal(handle_change_spy.calls[1][1], "fast")

            normal_key("k")
            press_enter(cursor_line())
            assert.spy(show_selector_spy).was.called(1)
        end)

        it("does not wrap j/k around the option rows", function()
            open_modal()

            normal_key("j")
            assert.equal(cursor_line(), 2)

            normal_key("j")
            assert.equal(cursor_line(), 2)

            normal_key("k")
            normal_key("k")
            assert.equal(cursor_line(), 1)
        end)
    end)

    describe("wraps content and keeps window height in sync", function()
        it("wraps a description wider than the modal", function()
            local description = string.rep("wide ", 39) .. "wide"
            config_options.options[1].description = description

            open_modal()

            local width = math.floor(vim.o.columns * 0.35)
            local rows = virt_lines()[0]
            assert.is_true(#rows > 2)
            assert.equal(rows[#rows], "")

            local text_rows = {}
            for index, row in ipairs(rows) do
                if index < #rows then
                    assert.is_true(vim.fn.strdisplaywidth(row) <= width)
                    text_rows[#text_rows + 1] = row
                end
            end

            assert.equal(table.concat(text_rows, " "), description)
            assert.equal(vim.api.nvim_win_get_height(winid), 2 + #rows)
        end)

        it(
            "resizes the window when a rerender changes the content height",
            function()
                schedule_stub = spy.stub(vim, "schedule")
                schedule_stub:invokes(function(callback)
                    callback()
                end)
                open_modal()
                assert.equal(vim.api.nvim_win_get_height(winid), 4)

                config_options.options[3] = {
                    id = "extra",
                    type = "boolean",
                    currentValue = false,
                    name = "Extra",
                    description = "Extra description",
                }

                press_enter(2)
                handle_change_spy.calls[1][3]()

                -- 3 option rows plus 2 descriptions and 2 separators.
                assert.equal(vim.api.nvim_win_get_height(winid), 7)
            end
        )

        it("splits a single word wider than the modal", function()
            local width = math.floor(vim.o.columns * 0.35)
            local long_word = string.rep("w", width + 10)
            local description = "before " .. long_word .. " after"
            config_options.options[2].description = description

            open_modal()

            local rows = virt_lines()[1]
            assert.is_true(#rows > 1)

            for _, row in ipairs(rows) do
                assert.is_true(vim.fn.strdisplaywidth(row) <= width)
            end

            local stripped = table.concat(rows):gsub("%s", "")
            assert.equal(stripped, (description:gsub("%s", "")))
            assert.equal(vim.api.nvim_win_get_height(winid), 4 + #rows)
        end)
    end)

    describe(
        "renders options and applies confirmed changes to the current session",
        function()
            it("binds no motion keys in the modal buffer", function()
                open_modal()

                local lhs = {}
                for _, mapping in
                    ipairs(vim.api.nvim_buf_get_keymap(bufnr, "n"))
                do
                    lhs[#lhs + 1] = mapping.lhs
                end
                table.sort(lhs)

                assert.same(lhs, { "<CR>", "<Esc>", "q" })
            end)

            it("renders checked booleans", function()
                config_options.options[2].currentValue = true
                open_modal()

                assert.equal(get_lines()[2], "Fast mode:  [x]")
            end)

            it("falls back to the raw select value", function()
                config_options.options[1].currentValue = "unknown"
                open_modal()

                assert.equal(
                    get_lines()[1],
                    "Model:      " .. select_icon .. " unknown"
                )
            end)

            it("renders an empty placeholder with no dispatch", function()
                config_options.options = {}
                open_modal()

                assert.same(get_lines(), { "No options available" })
                press_enter(1)
                assert.spy(handle_change_spy).was.called(0)
                assert.spy(show_selector_spy).was.called(0)
            end)

            it("toggles a false boolean and keeps the window open", function()
                open_modal()

                press_enter(2)

                assert.spy(handle_change_spy).was.called(1)
                assert.equal(handle_change_spy.calls[1][1], "fast")
                assert.equal(handle_change_spy.calls[1][2], true)
                assert.equal(type(handle_change_spy.calls[1][3]), "function")
                assert.is_true(vim.api.nvim_win_is_valid(winid))
            end)

            it("toggles a true boolean to false", function()
                config_options.options[2].currentValue = true
                open_modal()

                press_enter(2)

                assert.spy(handle_change_spy).was.called(1)
                assert.equal(handle_change_spy.calls[1][1], "fast")
                assert.equal(handle_change_spy.calls[1][2], false)
            end)

            it(
                "opens the existing selector and dispatches its selected value",
                function()
                    open_modal()

                    press_enter(1)

                    assert.spy(handle_change_spy).was.called(0)
                    assert.spy(show_selector_spy).was.called(1)
                    assert.equal(
                        show_selector_spy.calls[1][1],
                        config_options.options[1]
                    )
                    assert.equal(show_selector_spy.calls[1][2], "Select Model:")
                    assert.equal(
                        type(show_selector_spy.calls[1][3]),
                        "function"
                    )

                    show_selector_spy.calls[1][3]("sonnet")
                    assert.equal(handle_change_spy.calls[1][1], "model")
                    assert.equal(handle_change_spy.calls[1][2], "sonnet")
                    assert.equal(
                        type(handle_change_spy.calls[1][3]),
                        "function"
                    )
                    assert.is_true(vim.api.nvim_win_is_valid(winid))
                end
            )

            it("notifies when the selector has no selectable values", function()
                local Logger = require("agentic.utils.logger")
                local notify_stub = spy.stub(Logger, "notify")
                show_selector_spy = spy.new(function()
                    return false
                end)
                open_modal()

                press_enter(1)

                assert.spy(show_selector_spy).was.called(1)
                assert.spy(notify_stub).was.called(1)
                notify_stub:revert()
            end)

            it("rejects a selected value after the session changes", function()
                open_modal()
                press_enter(1)
                session_id = "sess-2"

                show_selector_spy.calls[1][3]("sonnet")

                assert.spy(handle_change_spy).was.called(0)
            end)

            it("rejects dispatch after the session changes", function()
                open_modal()
                session_id = "sess-2"

                press_enter(2)

                assert.spy(handle_change_spy).was.called(0)
                assert.spy(show_selector_spy).was.called(0)
            end)

            it("schedules a render after the change is confirmed", function()
                schedule_stub = spy.stub(vim, "schedule")
                schedule_stub:invokes(function(callback)
                    callback()
                end)
                open_modal()
                press_enter(2)
                config_options.options[2].currentValue = true

                assert.spy(handle_change_spy).was.called(1)
                handle_change_spy.calls[1][3]()

                assert.spy(schedule_stub).was.called(1)
                assert.equal(get_lines()[2], "Fast mode:  [x]")
            end)
        end
    )
end)
