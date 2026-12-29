-- According to the ACP protocol, a single agent process can handle multiple sessions.
-- A session is an isolated conversation with its own state and and context.
-- This file maintain one Agent process per provider.
-- We should NOT spawn multiple agent processes, but create new sessions instead.
-- Documentation for reference: https://agentclientprotocol.com/protocol/session-setup.md

local Config = require("agentic.config")
local Logger = require("agentic.utils.logger")
local ACPClient = require("agentic.acp.acp_client")
local ACPHealth = require("agentic.acp.acp_health")

--- @class agentic.acp.AgentInstance
local AgentInstance = {}

--- A Keyed list of agent instances by name
--- @private
--- @type table<agentic.UserConfig.ProviderName, agentic.acp.ACPClient|nil>
AgentInstance._instances = {}

--- Signal cleanup can precede VimLeavePre. The pending exit callbacks keep
--- these transports alive until libuv reaps the children.
--- @type table<agentic.acp.ACPTransportInstance, boolean>
AgentInstance._stopping = setmetatable({}, { __mode = "k" })

--- @param provider_name agentic.UserConfig.ProviderName
--- @param on_ready fun(client: agentic.acp.ACPClient)|nil
--- @return agentic.acp.ACPClient|nil client
function AgentInstance.get_instance(provider_name, on_ready)
    local client = AgentInstance._instances[provider_name]

    if client then
        if on_ready then
            on_ready(client)
        end
        return client
    end

    if not ACPHealth.check_configured_provider(provider_name) then
        return nil
    end

    local config = Config.acp_providers[provider_name]

    if not config then
        return nil
    end

    Logger.debug(
        "Creating new ACP agent instance for provider: " .. provider_name
    )

    client = ACPClient:new(config, on_ready or function() end, function(agent)
        require("agentic.session_registry").reconnect_agent(agent, true)
    end)
    AgentInstance._instances[provider_name] = client

    return client
end

--- Cleanup all active instances and processes
--- This is called automatically on VimLeavePre and signal handlers
--- Can also be called manually if needed
--- @param timeout_ms integer|nil
function AgentInstance:cleanup_all(timeout_ms)
    local instances = self._instances
    self._instances = {}
    for _name, instance in pairs(instances) do
        if instance then
            if instance.transport then
                self._stopping[instance.transport] = true
            end
            pcall(function()
                instance:stop()
            end)
        end
    end

    if timeout_ms then
        local deadline = vim.uv.now() + timeout_ms
        for transport in pairs(self._stopping) do
            transport:wait_for_exit(math.max(0, deadline - vim.uv.now()))
        end
    end
end

return AgentInstance
