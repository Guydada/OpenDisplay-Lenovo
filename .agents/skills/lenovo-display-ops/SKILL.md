---
name: lenovo-display-ops
description: >-
  Build, test, and diagnose Lenovo Legion Y34wz-30 DDC/USB lighting, HDMI-CEC
  conflicts, Homebrew source packaging, and stranded-display recovery in
  OpenDisplay-Lenovo. Trigger on Lenovo hardware, DDC/HID, CEC, or rescue tasks.
---

# Lenovo Display Operations & Hardware Diagnostics

## Verification Workflow

1. Run cross-platform unit/state-machine tests first: `make test` (`swift test --parallel`).
2. Run local app + lighting suites: `scripts/build-lenovo-local.sh && scripts/test-lenovo-lighting.sh`.
3. Verify the public-API-only build scheme when touching providers (`OpenDisplay-PublicAPIOnly`).
4. Before any live hardware write, run non-mutating probes:
   ```sh
   opendisplay-lenovo lenovo main lighting-status
   opendisplay-lenovo lenovo main color 123456 42 --dry-run
   ```
5. Keep only one running copy of OpenDisplay at a time (upstream and fork share bundle/settings identity).
6. For Homebrew releases: bump version in `project.yml` and pin the matching source tarball + SHA-256 in `Formula/`.

## Empirical References (On Demand)

- Hardware probe results, 168-byte USB HID report layout, and macOS HDMI-CEC / Screen Sharing findings: [y34wz-30-hardware.md](references/y34wz-30-hardware.md)
- Stranded-display WindowServer reset & diagnostic bundle procedure: [stranded-display-recovery.md](references/stranded-display-recovery.md)
