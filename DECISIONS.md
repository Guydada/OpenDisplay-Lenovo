# Architectural Decisions & Rejected Graveyard (`DECISIONS.md`)

Append-only ledger of *why* and *what was rejected* (code shows *how*).

| ID | Decision | Status | Rationale |
|----|----------|--------|-----------|
| D-016 | Enforce single-instance ownership with a process-lifetime `flock` plus established-incumbent legacy fallback | Accepted | macOS wraps PIDs around ~99998 and omits `NSRunningApplication.launchDate` outside Launch Services, breaking raw PID or `launchDate`-only comparisons. Primary guard acquires a nonblocking `flock(LOCK_EX \| LOCK_NB)` under `Application Support/OpenDisplay/<bundleID>.lock` (`O_NOFOLLOW`, `O_CLOEXEC`, auto-released on exit/crash; authoritative among lock-aware contenders so concurrent launches always leave exactly one survivor). When the lock is acquired, legacy fallback yields to any already-launched (`isFinishedLaunching == true`) non-self sibling unconditionally (even with missing or tied timestamps; known minor transitional limit: a pre-lock copy and lock-aware copy launched in the exact same instant before either finishes launching can both proceed), selecting among incumbents and handling degraded lock-unavailable fallback via the strict total order `(hasLaunchDate, launchDate ?? proc_pidinfo(PROC_PIDTBSDINFO), pid)`, while logging bundle-path mismatches or lock degradation. Evidence: [#2](https://github.com/Guydada/OpenDisplay-Lenovo/issues/2). *(2026-12-22)* |
| D-015 | Adopt Agent-OS docless + Code-as-Truth standard over 24-file `Docs/` tree | Accepted | Retired stale planning/PRD sprawl (`PRD.md`, `PROGRESS.md`, issue batches, roadmap); promoted decisions here, moved Y34wz-30 empirical hardware notes & stranded-display recovery into `.agents/skills/lenovo-display-ops/references/`, and added fail-closed Makefile + `scripts/check-invariants.py --self-test`. *(2026-12-08)* |
| D-014 | Mitigate Y34wz-30 HDMI-CEC conflicts via monitor OSD instead of macOS/SIP overrides | Accepted | Turning off **OSD → Port Settings → Mirrored Power Button → HDMI** stops macOS `corercd` wake input-hijacks, disconnect `<Standby>` shutoffs, and the 5/sec `<Give Device Vendor ID>` loop without disabling SIP, modifying system daemons, or replacing the HDMI cable. Rejected: tampering with `corercd`/SIP (fragile/unsafe) and mandatory USB-C→DP cable swap. Evidence: [#1](https://github.com/Guydada/OpenDisplay-Lenovo/issues/1). |
| D-013 | Classify virtual displays via computed properties and refuse conflicting single-candidate DDC fallback | Accepted | Keeps `~/Library/Application Support/OpenDisplay/*.json` wire-compatible with upstream `aquitaine/OpenDisplay` while excluding Apple's `"Screen Sharing Virtual Display"` (`0x6161706c`/`0x1234`) from EDID, DDC, wake/layout/notification/audio policies, and refusing to bind an identity-conflicting single `IOAVService` proxy. Rejected: adding a new `DisplayClass`/`ConnectionTransport` Codable raw value (breaks shared-store round-trips). Evidence: `28d78cb`, `726/726` unit tests. |
| D-001 | Core / Labs product split | Accepted | Keeps experimental system mechanisms out of normal startup & recovery. |
| D-002 | Apple Silicon is the certified lifecycle baseline | Accepted | Public evidence shows materially different Intel behavior. |
| D-003 | Logical disconnect is a transaction, not a direct command | Accepted | Enables preflight, checkpoint, verification, rollback, audit (`Packages/TopologyCore`). |
| D-004 | Ship a standalone rescue utility | Accepted | Main UI may live on the very display being removed (`Apps/OpenDisplayRescue`). |
| D-005 | Normal quit reconnects managed-offline displays by default | Accepted | Conservative recovery expectation; persistence stays explicit. |
| D-006 | No analytics by default | Accepted | Open-source trust; display/capture sensitivity. |
| D-007 | Direct signed/notarized (or source Homebrew) distribution over App Store | Accepted | Advanced lifecycle/DDC/USB features do not fit App Store sandbox constraints. |
| D-008 | Maintain a public-API-only build path | Accepted | Reduces platform/legal risk; preserves a stable subset (`OpenDisplay-PublicAPIOnly`). |
| D-009 | Stable internal IDs + scored fingerprint evidence | Accepted | Transient display IDs and identical hardware make single-key identity unsafe (`Packages/DisplayDomain/Identity.swift`). |
| D-010 | Provider call success is not product success | Accepted | All applicable operations require observation/read-back or an explicit `unverified` result. |
| D-011 | License direction: GPL-3.0-or-later | Accepted | Strong copyleft supports the open-source goal. |
| D-012 | Project name: OpenDisplay (fork: OpenDisplay Lenovo) | Accepted | Distinguishes fork packaging while keeping upstream store compatibility. |

## Code Ownership Map

- D-003 / D-010 → `Packages/TopologyCore` (`TopologyCoordinator`, `SafetyEngine`), `Packages/DisplayDomain/LifecycleState.swift`
- D-009 → `Packages/DisplayDomain/Identity.swift` (`IdentityScorer`)
- D-001 / D-008 → `Packages/ProviderInterfaces` (public-API-only isolation)
- D-004 → `Apps/OpenDisplayRescue` (`CheckpointStore` reader)
- D-013 → `Packages/DisplayDomain/Sources/DisplayDomain/{DisplayActivity,DisplayModels,DDCServiceMatcher}.swift`, `Providers/CoreGraphicsProvider/`, `Providers/ExperimentalLifecycleProvider/Sources/DDCControl.swift`
- D-014 → [Y34wz-30 hardware & HDMI-CEC notes](.agents/skills/lenovo-display-ops/references/y34wz-30-hardware.md#hdmi-cec-and-macos-screen-sharing)
