# Quantus desktop wallet

Flutter desktop wallet for macOS, Windows and Linux. It shares wallet logic
with the mobile app through `wallet_core` and chain access through
`quantus_sdk`.

Run it from this directory:

```bash
flutter run -d macos   # or: -d windows, -d linux
```

## Approval on Linux

Before the wallet shows a recovery phrase or resets, it asks the person at
the computer to prove they own it. macOS and Windows have a system prompt for
that. On Linux the app asks for the wallet password, the one that seals the
recovery phrases, in a prompt of its own.
