# Security

## Supported versions

Only the latest release gets security fixes.

## Reporting a vulnerability

Please use GitHub's private vulnerability reporting (Security › Report a vulnerability) rather than a public issue.
You should hear back within 7 days.

In scope: anything that lets Notchpod read data it shouldn't (for example clipboard items marked as passwords),
escape the App Sandbox, control apps other than the ones listed in its entitlements, or reach the network.

## How releases are made

Releases are built from a tagged commit, signed with a Developer ID, notarized by Apple and published with a SHA-256
checksum. Both builds are sandboxed with no network entitlement.
