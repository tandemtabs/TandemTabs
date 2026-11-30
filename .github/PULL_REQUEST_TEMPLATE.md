## Summary

<!-- What does this change and why? Link related issues (e.g. "Closes #12"). -->

## How tested

<!-- Unit tests, manual steps, macOS version, apps involved. -->

- [ ] `swift test --package-path Packages/TandemKit` passes
- [ ] App builds (`xcodegen generate` + Xcode, or `scripts/build-release.sh 0.0.0-dev`)

## Checklist

- [ ] Conventional-commit messages (`feat:`, `fix:`, `docs:`, …)
- [ ] `CHANGELOG.md` updated under `[Unreleased]` for user-facing changes
- [ ] No edits to the generated `TandemTabs.xcodeproj` (edit `project.yml` instead)
- [ ] Any private API use stays inside `PrivateBridge` and has an ADR
- [ ] Docs updated if behavior or setup changed

## Screenshots / recordings

<!-- For UI changes. -->
