# opendisplay (CLI)

macOS Swift ArgumentParser CLI routing all get/set/toggle/scene/lifecycle/Lenovo commands through the same `AutomationGateway` (identity, safety, transaction, verification, and audit path) as the menu-bar UI.

## Authoritative Code

- CLI commands & argument definitions: `Tools/opendisplay/`
- Machine-readable JSON envelopes (`ResultEnvelope`, `ListenEvent`): `Packages/AutomationSchema/`
- Selectors (`alias:`, `tag:`, `group:`): `Packages/DisplayDomain/`
- Ambient light & lid sensors: `AmbientLight.swift`, `LidStatePolicy`

## Key Behavior Notes

- Supports `--json` and `--dry-run` on mutating commands; ambiguous selectors exit non-zero without mutating.
- `listen` streams line-buffered JSON (`brightness` requires **Broadcast OSD events** in Settings; `config` is always active).
- `layout protect|unprotect|status` and `group list|create|delete|add|remove` share `settings.json` with the app (quit the app before mutating groups from CLI so in-memory settings do not overwrite edits).
