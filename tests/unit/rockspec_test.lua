local assert = require("tests.helpers.assert")

local ROCKS = "agentic.nvim-dev-1.rockspec"

local function load_rockspec()
    local env = {}
    local chunk, load_err = loadfile(ROCKS)
    if not chunk then
        error("failed to load " .. ROCKS .. ": " .. tostring(load_err))
    end
    setfenv(chunk, env)
    local ok, run_err = pcall(chunk)
    if not ok then
        error("failed to run " .. ROCKS .. ": " .. tostring(run_err))
    end
    assert.is_nil(run_err)
    return env
end

describe("rockspec packages agentic.nvim for LuaRocks", function()
    it("declares format, identity, source, and license", function()
        local spec = load_rockspec()
        assert.equal(spec.rockspec_format, "3.0")
        assert.equal(spec.package, "agentic.nvim")
        assert.equal(spec.version, "dev-1")
        assert.equal(
            spec.source.url,
            "git+https://github.com/carlos-algms/agentic.nvim.git"
        )
        assert.equal(spec.description.license, "MIT")
    end)

    it("uses a simple builtin build that copies doc", function()
        local spec = load_rockspec()
        assert.equal(spec.build.type, "builtin")
        assert.is_nil(spec.build.modules)
        assert.same(spec.build.copy_directories, { "doc" })
    end)

    it("depends only on Lua 5.1 so lazy.nvim skips rockspec builds", function()
        local spec = load_rockspec()
        assert.same(spec.dependencies, { "lua == 5.1" })
    end)
end)
