---
name: agentic-acp-docs-and-schema
description: >
  Official ACP schema, events, and rules for this plugin's provider work. Use
  when the work depends on ACP data, or the user asks about ACP schema, events,
  rules, or docs.
---

# ACP documentation and schema

Official docs:

- Complete Schema: https://agentclientprotocol.com/protocol/schema.md
- Overview: https://agentclientprotocol.com/protocol/overview.md
- Initialization: https://agentclientprotocol.com/protocol/initialization.md
- Session Setup: https://agentclientprotocol.com/protocol/session-setup.md
- Config Options: https://agentclientprotocol.com/protocol/session-config-options.md
- Prompt Turn: https://agentclientprotocol.com/protocol/prompt-turn.md
- Content: https://agentclientprotocol.com/protocol/content.md
- Tool Calls: https://agentclientprotocol.com/protocol/tool-calls
- File System: https://agentclientprotocol.com/protocol/file-system.md
- Terminals: https://agentclientprotocol.com/protocol/terminals.md
- Agent Plan: https://agentclientprotocol.com/protocol/agent-plan.md
- Session Modes: https://agentclientprotocol.com/protocol/session-modes.md
- Slash Commands: https://agentclientprotocol.com/protocol/slash-commands.md
- Extensibility: https://agentclientprotocol.com/protocol/extensibility.md
- Transports: https://agentclientprotocol.com/protocol/transports.md

## No partial file acceptance

Users accept or reject a file's changes as a unit. ACP is async and transactional
(all-or-nothing tool calls). Partial acceptance requires workarounds such as
auto-accept followed by partial revert; it is out of scope.
