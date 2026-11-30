# Repository audit — baseline of the Rust rewrite

Performed before any change landed. Evidence: GitHub contents API plus direct
repository reads at HEAD `5d0f8413e03904f2111fb7579ecf0916840dd97f` (branch
`main`).

## Findings

| Item | Result |
| --- | --- |
| Files on default branch | 1 — `README.md` (8 bytes, content `# Kairoi`) |
| Source code | none |
| Build system / manifests / lockfile | none |
| CI | none |
| Tests | none |
| History | single stub commit |
| Architecture or functionality to preserve | none |

## Consequences

1. The default branch contained only a one-line README stub; there was no
   existing implementation whose behavior needed preservation. The rewrite
   therefore defines its architecture from scratch (see `ARCHITECTURE.md`)
   while preserving **project history**: all work branches from the existing
   default-branch commit, and the default branch itself stays untouched until
   the replacement is verified end to end.
2. The functional specification is MangoWM (github.com/DreamMaoMao/mango), a
   wlroots-based, dwl-inspired Wayland compositor. Its documented feature set
   (layouts, tags, window states, scratchpads, animations, effects, IPC, IME,
   XWayland) is the parity target; see `FEATURE-PARITY.md`.
3. Obsolete dependencies: none existed; the new dependency set is minimal by
   design (see `ARCHITECTURE.md` for the exact list and rationale).
