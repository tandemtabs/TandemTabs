# Security Policy

## Supported versions

TandemTabs is pre-1.0. Only the latest release receives security fixes.

| Version | Supported |
| --- | --- |
| Latest release | Yes |
| Older releases | No |

## Reporting a vulnerability

**Please do not report security vulnerabilities through public issues, discussions or pull requests.**

Use GitHub's private vulnerability reporting instead:

1. Go to the repository's **Security** tab.
2. Click **Report a vulnerability**.
3. Describe the issue, the affected version and macOS version, steps to reproduce, and the impact.

Only the maintainers can see the report. We aim to acknowledge reports within 7 days and to keep
you updated until a fix ships. We credit reporters in the release notes unless you prefer to stay
anonymous.

## Scope

TandemTabs uses the macOS Accessibility permission to move and raise other apps' windows. It does
not read window contents or record the screen. Issues of particular interest:

- anything that lets another process abuse TandemTabs' Accessibility trust
- unexpected network access or data collection
- tampered or incorrectly signed release artifacts (compare against the `.sha256` file on the release)
