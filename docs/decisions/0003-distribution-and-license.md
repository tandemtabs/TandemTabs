# ADR-0003: Direct distribution, free, MIT-licensed

- Status: accepted
- Date: 2026-11-30

## Decision
- License: MIT. Price: free.
- Distribution: a GitHub Releases DMG, built by CI on `v*` tags. Semantic versioning: MARKETING_VERSION comes from the tag, CURRENT_PROJECT_VERSION from the CI run number.
- Signing: Developer ID + notarization when the secrets are configured. Until then, releases are ad-hoc signed and the README explains the Gatekeeper "Open Anyway" step.
- Not on the Mac App Store: a sandboxed app cannot control other apps' windows through Accessibility.
- Auto-update (Sparkle) comes later.
- Bundle ID: `io.github.omar-ahmed-saad.TandemTabs` (`.dev` suffix for Debug builds).
