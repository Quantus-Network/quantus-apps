# Quantus Apps

## Quantus Mobile App

## Quantus SDK

- Contains Polkadart and Flutter Rust bindings
- Base for building the apps

## Releases

See [ANDROID_RELEASES.md](ANDROID_RELEASES.md) for how Android APKs are built and signed, and how to verify one.

### Backup reminder smoke test

In a debug build, open **Settings → Nudge Testing** on mobile or desktop. On mobile, you can also long-press the Quantus logo on Welcome without setting up a wallet.

Each button simulates a created wallet crossing the selected balance for the first time. The test starts at the exact balance with earlier reminders cleared, then adds one base unit. The USD test uses a price of USD 1 per QTC. The preview uses test words and leaves the clipboard and real wallet history untouched.

| Balance exceeded | Mobile | Desktop |
| --- | --- | --- |
| 0 QTC | Back up your phrase | Back up your seed phrase |
| 10 QTC | Back up your phrase | Is your seed phrase backed up? |
| 50 QTC | No reminder | No reminder |
| 100 QTC | Back up your phrase | Is your seed phrase backed up? |
| 1,000 QTC | Back up your phrase | Is your seed phrase backed up? |
| USD 10,000 | Back up your phrase | Is your seed phrase backed up? |

1. Open the 0 QTC reminder. Check that it offers **Show my seed phrase** and **Remind me later**. Choose **Remind me later** and verify the preview clears.
2. Try the other balances in any order. Follow-ups also let you acknowledge a prior backup (**I already backed it up** on mobile). Select 50 QTC after a reminder to check that the previous banner disappears.
3. Repeat a test and open the phrase screen. On mobile, tick the checkbox first and check that **Copy** and **Done** stay disabled until the words are revealed. On desktop, check the privacy reminder. Then reveal or copy the test words. Verify the preview clears on return.
4. Leave Nudge Testing and check that Home still shows only real reminders. Imported wallets and wallets with unknown origin never trigger one. Release builds should have no Nudge Testing entry or Welcome shortcut.

## Install with Obtainium

On Android, [Obtainium](https://github.com/ImranR98/Obtainium) installs both wallets from this repository's GitHub releases and keeps them up to date.

| Quantus Wallet | Quantus Cold Wallet |
| --- | --- |
| <a href="https://apps.obtainium.imranr.dev/redirect?r=obtainium://app/%7B%22id%22%3A%22com.quantus.wallet%22%2C%22url%22%3A%22https%3A%2F%2Fgithub.com%2FQuantus-Network%2Fquantus-apps%22%2C%22author%22%3A%22Quantus%20Network%22%2C%22name%22%3A%22Quantus%20Wallet%22%2C%22additionalSettings%22%3A%22%7B%5C%22filterReleaseTitlesByRegEx%5C%22%3A%5C%22%5EQuantus%20Wallet%20%5C%5C%5C%5Cd%5C%22%7D%22%7D"><img src=".github/assets/badge_obtainium.png" alt="Get Quantus Wallet on Obtainium" height="48"></a> | <a href="https://apps.obtainium.imranr.dev/redirect?r=obtainium://app/%7B%22id%22%3A%22com.quantus.coldwallet%22%2C%22url%22%3A%22https%3A%2F%2Fgithub.com%2FQuantus-Network%2Fquantus-apps%22%2C%22author%22%3A%22Quantus%20Network%22%2C%22name%22%3A%22Quantus%20Cold%20Wallet%22%2C%22additionalSettings%22%3A%22%7B%5C%22filterReleaseTitlesByRegEx%5C%22%3A%5C%22%5EQuantus%20Cold%20Wallet%20%5C%5C%5C%5Cd%5C%22%7D%22%7D"><img src=".github/assets/badge_obtainium.png" alt="Get Quantus Cold Wallet on Obtainium" height="48"></a> |

A GitHub APK and a Google Play install are signed with different keys, so neither can update the other. See [ANDROID_RELEASES.md](ANDROID_RELEASES.md).
