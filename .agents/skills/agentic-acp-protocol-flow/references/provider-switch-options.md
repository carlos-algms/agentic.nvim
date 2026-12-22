# Provider Switch and Config Options

## Provider switch

`provider_switcher.lua::apply_provider_switch`:

1. Create a replacement `SessionManager` through the target provider's shared
   `AgentInstance` and begin ACP session creation.
2. Wait for `on_session_ready`. Keep the old session registered until then so a
   subprocess failure does not discard the transcript.
3. When the replacement becomes ready, run `prepare`: copy continuity from the
   source to the target, including chat history, title, staged files, code
   selections, diagnostics, nonblank input, and `history_to_send`.
   `MessageWriter:replay_history_messages` repaints the chat buffer from the
   copied transcript.
4. Commit the replacement and destroy the old `SessionManager`.
5. The configured default provider is not changed.

The new provider receives prior conversation context lazily: `history_to_send`
is prepended to the next submitted prompt through
`ChatHistory.prepend_restored_messages`. Nothing is sent during the switch. Do
not add another resend without explicit user opt-in; it can double-bill tokens
and change perceived behavior.

## Modes, models, thought level

`SessionManager:complete_start` applies start metadata through
`_apply_start_metadata` and dispatches on `SessionCreationResponse`:

- `response.configOptions` present: `SessionManager:_handle_new_config_options`
  delegates to `AgentConfigOptions:set_options`
- otherwise legacy path: `response.modes` populates `AgentModes`, and
  `response.models` populates `AgentModels`

Selectors are keymap-driven:

- `Config.keymaps.widget.change_mode`
- `Config.keymaps.widget.switch_model`
- `Config.keymaps.widget.change_thought_level`

They use `vim.ui.select`. No public `init.lua` entry exists.
