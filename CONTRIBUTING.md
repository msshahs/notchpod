# Contributing

Thanks for helping. A few things keep Notchpod small, private and easy on the battery:

- **Open an issue first** for anything bigger than a bug fix, so we can agree on the approach.
- **No network code, no private APIs in the App Store build, no new dependencies.** `scripts/verify-privacy.sh`
  fails the build on a network entitlement or symbol, a private framework, or Accessibility and event-tap calls.
- **No polling.** Use notifications and events. A timer or global monitor needs an `energy-ok:` comment explaining
  why; the privacy script checks for it. Measure with `scripts/energy-check.sh 60`.
- **Logic goes in `NotchpodCore`** with a test in `Tests/`.
- **Ask for permissions only when a feature is turned on**, and explain why in the prompt text.

Before you open a pull request:

```sh
swift test
scripts/make-app.sh && scripts/verify-privacy.sh
```

By contributing you agree that your contribution is licensed under the MIT License.
