# Quantus Apps

## Quantus Mobile App

## Quantus Miner App (UI)

## Quantus SDK

- Contains Polkadart and Flutter Rust bindings
- Base for building miner and mobile apps

## Releases

See [ANDROID_RELEASES.md](ANDROID_RELEASES.md) for how Android APKs are built and signed, and how to verify one.

## Install with Obtainium

On Android, [Obtainium](https://github.com/ImranR98/Obtainium) installs both wallets from this repository's GitHub releases and keeps them up to date.

| Quantus Wallet | Quantus Cold Wallet |
| --- | --- |
| <a href="https://apps.obtainium.imranr.dev/redirect?r=obtainium://app/%7B%22id%22%3A%22com.quantus.wallet%22%2C%22url%22%3A%22https%3A%2F%2Fgithub.com%2FQuantus-Network%2Fquantus-apps%22%2C%22author%22%3A%22Quantus%20Network%22%2C%22name%22%3A%22Quantus%20Wallet%22%2C%22additionalSettings%22%3A%22%7B%5C%22filterReleaseTitlesByRegEx%5C%22%3A%5C%22%5EQuantus%20Wallet%20%5C%5C%5C%5Cd%5C%22%7D%22%7D"><img src=".github/assets/badge_obtainium.png" alt="Get Quantus Wallet on Obtainium" height="48"></a> | <a href="https://apps.obtainium.imranr.dev/redirect?r=obtainium://app/%7B%22id%22%3A%22com.quantus.coldwallet%22%2C%22url%22%3A%22https%3A%2F%2Fgithub.com%2FQuantus-Network%2Fquantus-apps%22%2C%22author%22%3A%22Quantus%20Network%22%2C%22name%22%3A%22Quantus%20Cold%20Wallet%22%2C%22additionalSettings%22%3A%22%7B%5C%22filterReleaseTitlesByRegEx%5C%22%3A%5C%22%5EQuantus%20Cold%20Wallet%20%5C%5C%5C%5Cd%5C%22%7D%22%7D"><img src=".github/assets/badge_obtainium.png" alt="Get Quantus Cold Wallet on Obtainium" height="48"></a> |

A GitHub APK and a Google Play install are signed with different keys, so neither can update the other. See [ANDROID_RELEASES.md](ANDROID_RELEASES.md).
