rockspec_format = "3.0"
package = "agentic.nvim"
version = "dev-1"

description = {
    summary = "Agentic Chat Interface in Neovim with ACP providers",
    detailed = "Agentic.nvim brings AI agents to Neovim through the Agent Client "
        .. "Protocol (ACP), using providers such as Claude, Gemini, Codex, "
        .. "OpenCode, and Cursor.",
    license = "MIT",
    homepage = "https://github.com/carlos-algms/agentic.nvim",
    issues_url = "https://github.com/carlos-algms/agentic.nvim/issues",
    labels = {
        "neovim",
        "ai",
        "acp",
    },
}

dependencies = {
    "lua == 5.1",
}

source = {
    url = "git+https://github.com/carlos-algms/agentic.nvim.git",
}

build = {
    type = "builtin",
    copy_directories = {
        "doc",
    },
}
