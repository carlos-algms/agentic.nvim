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

--- @private
--- @type table<agentic.acp.ACPClient, integer>
AgentInstance._listing_users = {}

--- @param provider_name agentic.UserConfig.ProviderName
--- @param on_ready fun(client: agentic.acp.ACPClient)|nil
--- @return agentic.acp.ACPClient|nil client
local function get_or_create(provider_name, on_ready)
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

--- @param provider_name agentic.UserConfig.ProviderName
--- @param on_ready fun(client: agentic.acp.ACPClient)|nil
--- @return agentic.acp.ACPClient|nil client
function AgentInstance.get_instance(provider_name, on_ready)
    local cached = AgentInstance._instances[provider_name]
    if cached then
        AgentInstance._listing_users[cached] = nil
    end
    return get_or_create(provider_name, on_ready)
end

--- @param provider_name agentic.UserConfig.ProviderName
--- @return agentic.acp.ACPClient|nil client
--- @return fun() release
function AgentInstance.acquire_for_listing(provider_name)
    local cached = AgentInstance._instances[provider_name]
    local client = cached or get_or_create(provider_name, nil)
    if not client or (cached and not AgentInstance._listing_users[cached]) then
        return client, function() end
    end

    AgentInstance._listing_users[client] = (
        AgentInstance._listing_users[client] or 0
    ) + 1
    local released = false
    return client,
        function()
            local count = AgentInstance._listing_users[client]
            if released or not count then
                return
            end
            released = true
            if count > 1 then
                AgentInstance._listing_users[client] = count - 1
                return
            end

            AgentInstance._listing_users[client] = nil
            AgentInstance._instances[provider_name] = nil
            client:stop()
        end
end

--- Cleanup all active instances and processes
--- This is called automatically on VimLeavePre and signal handlers
--- Can also be called manually if needed
function AgentInstance:cleanup_all()
    for _name, instance in pairs(self._instances) do
        if instance then
            pcall(function()
                instance:stop()
            end)
        end
    end

    self._instances = {}
    self._listing_users = {}
end

return AgentInstance
