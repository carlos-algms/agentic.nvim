# Provider Switch and Config Options

## Provider switch

`provider_switcher.lua::apply_provider_switch`:

1. Create a replacement `SessionManager` through the target provider's shared
   `AgentInstance` and begin ACP session creation.
2. Wait for `on_session_ready`. Keep the old session registered until then so a
   subprocess failure does not discard the transcript.
3. Destroy the old `SessionManager` and swap `Config.provider`.
4. Transfer chat history, staged files, and code selections to the replacement.
5. Call `MessageWriter:replay_history_messages` to repaint the chat buffer from
   prior UI history.

The new provider receives zero prior LLM context: no `send_prompt`
re-injection and no bulk history payload. Do not add lazy history resend without
explicit user opt-in; it can double-bill tokens and change perceived behavior.

## Modes, models, thought level

`SessionManager:new_session` dispatches on `SessionCreationResponse`:

- `response.configOptions` present: handled by
  `AgentConfigOptions:_handle_new_config_options`
- otherwise legacy path: `response.modes` populates `AgentModes`, and
  `response.models` populates `AgentModels`

Selectors are keymap-driven:

- `Config.keymaps.widget.change_mode`
- `Config.keymaps.widget.switch_model`
- `Config.keymaps.widget.change_thought_level`

They use `vim.ui.select`. No public `init.lua` entry exists.
