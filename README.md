# Quantus Apps

## Quantus Mobile App

## Quantus SDK

- Contains Polkadart and Flutter Rust bindings
- Base for building the apps

## Releases

See [ANDROID_RELEASES.md](ANDROID_RELEASES.md) for how Android APKs are built and signed, and how to verify one.

### Backup reminder smoke test

Run this check in a debug build before each wallet release. On mobile, long-press the Quantus logo on Welcome to test without creating a wallet. With an existing wallet on mobile or desktop, open **Settings → Nudge Testing**. The simulator uses two synthetic wallets, placeholder words, an in-memory clock and a fixed price of USD 1 per QTC. Its Copy action leaves the clipboard unchanged.

1. Run **First deposit**. Open the banner in the mobile preview or use **Show on Home**. Check that the first prompt offers **Show my recovery phrase** and **Remind me later**. Go back and verify the banner stays visible.
2. Choose **Remind me later**, then advance **+24 hours**. Check that the follow-up also offers to acknowledge an existing backup. Open the phrase screen, check the privacy reminder, and reveal the test words. Repeat with Copy. Each action should clear the banner. Advance **+6 months** to see the next reminder.
3. Run the balance scenarios and check each result. In **99 → 101 → 90 → 110 QTC**, the 100 QTC reminder should appear at 101 only. Try custom amounts exactly at and just above 10, 100 and 1,000 QTC. Imported wallets should stay quiet through 100 QTC. Check the USD scenario separately.
4. Select a different wallet or account and send a balance notification. Check that the label identifies the funded wallet and the active account stays selected. **Clear all flags and recheck balances** replays current balances. **Reset simulation** clears balances too.
5. On mobile with an existing wallet, run **Deposit in 10 seconds**, tap **Show on Home** and open a swap. Stay there until the deposit arrives. Verify the swap stays open and the banner is visible when you return Home. No transaction is needed.
6. Choose **Exit simulation** or leave the Welcome preview. Confirm that release builds have no Nudge Testing entry or Welcome shortcut.

## Install with Obtainium

On Android, [Obtainium](https://github.com/ImranR98/Obtainium) installs both wallets from this repository's GitHub releases and keeps them up to date.

| Quantus Wallet | Quantus Cold Wallet |
| --- | --- |
| <a href="https://apps.obtainium.imranr.dev/redirect?r=obtainium://app/%7B%22id%22%3A%22com.quantus.wallet%22%2C%22url%22%3A%22https%3A%2F%2Fgithub.com%2FQuantus-Network%2Fquantus-apps%22%2C%22author%22%3A%22Quantus%20Network%22%2C%22name%22%3A%22Quantus%20Wallet%22%2C%22additionalSettings%22%3A%22%7B%5C%22filterReleaseTitlesByRegEx%5C%22%3A%5C%22%5EQuantus%20Wallet%20%5C%5C%5C%5Cd%5C%22%7D%22%7D"><img src=".github/assets/badge_obtainium.png" alt="Get Quantus Wallet on Obtainium" height="48"></a> | <a href="https://apps.obtainium.imranr.dev/redirect?r=obtainium://app/%7B%22id%22%3A%22com.quantus.coldwallet%22%2C%22url%22%3A%22https%3A%2F%2Fgithub.com%2FQuantus-Network%2Fquantus-apps%22%2C%22author%22%3A%22Quantus%20Network%22%2C%22name%22%3A%22Quantus%20Cold%20Wallet%22%2C%22additionalSettings%22%3A%22%7B%5C%22filterReleaseTitlesByRegEx%5C%22%3A%5C%22%5EQuantus%20Cold%20Wallet%20%5C%5C%5C%5Cd%5C%22%7D%22%7D"><img src=".github/assets/badge_obtainium.png" alt="Get Quantus Cold Wallet on Obtainium" height="48"></a> |

A GitHub APK and a Google Play install are signed with different keys, so neither can update the other. See [ANDROID_RELEASES.md](ANDROID_RELEASES.md).
