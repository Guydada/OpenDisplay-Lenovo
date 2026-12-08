# OpenDisplay Lenovo (`AGENTS.md`)

Code (`Packages/`, `Providers/`, `Apps/`, `Tools/`), `project.yml`, tests, and `scripts/check-invariants.py` are the source of truth. Start with [README.md](README.md), [DECISIONS.md](DECISIONS.md), and [lenovo-display-ops](.agents/skills/lenovo-display-ops/SKILL.md).

## Commands

```sh
make test
./scripts/check-invariants.py && ./scripts/check-invariants.py --self-test
./scripts/check-docs.sh && ./scripts/check-private.sh
scripts/build-lenovo-local.sh && scripts/test-lenovo-lighting.sh
```

## Rules Automated Checks Cannot Catch

- Identify the Lenovo model on both the display and DDC binding before sending model-specific settings; keep indexed DDC writes together under the bus lock.
- Use the dedicated USB feature transport for strip colors, require one matching monitor and controller, and report successful writes separately from physical observations.
- Start hardware checks with `lenovo <selector> lighting-status` and `color … --dry-run`; live hardware writes require deliberate operator action.
- Run the `OpenDisplay-PublicAPIOnly` scheme locally when changing providers; run only one app copy at a time (fork shares app identity with upstream).
- Keep distribution source-based: version in `project.yml` and pin the matching source archive + SHA-256 in `Formula/`.
