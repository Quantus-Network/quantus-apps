# Desktop release signing

Every desktop release on GitHub carries `SHA256SUMS`, the SHA-256 of each of its files, and `SHA256SUMS.asc`, a GPG signature of that list by the Quantus release key. The release job makes both with `sign_desktop_release.sh`.

Release key: **Quantus Labs Desktop Releases &lt;security@quantus.com&gt;**, fingerprint
`390F 6BA1 05C3 C362 4A2E  BE31 7AFE 832B BB3D 9D85`.

## Checking a download

```sh
gpg --import quantus-desktop-release-key.asc        # once; the file is in this folder
gpg --verify SHA256SUMS.asc SHA256SUMS               # must say "Good signature" from the key above
sha256sum --ignore-missing -c SHA256SUMS             # must say OK for the file you downloaded
```

On a Mac, use `shasum -a 256 --ignore-missing -c SHA256SUMS` if `sha256sum` is missing.

## The key's parts

| Part | What it is for | Where it lives |
|---|---|---|
| Public key (`quantus-desktop-release-key.asc`) | Checking signatures | This folder, and wherever downloads are offered |
| Signing subkey, secret | Signing each release | Only the GitHub secret `DESKTOP_RELEASE_GPG_KEY` (its passphrase: `DESKTOP_RELEASE_GPG_PASSPHRASE`) |
| Main key, secret | Looking after the key: new subkeys, expiry, revoking a subkey | Offline backup |
| Revocation certificate (`.rev`) | Revoking the whole key, even without the main key's secret | Offline backup, apart from the main key's |

The main key only certifies (5 years); a signing subkey signs (2 years). A leaked subkey is revoked and replaced, and people keep trusting the same main key.

## Looking after the key

Run `manage_release_key.sh` in a Terminal on the Mac, from this folder. gpg asks for the key's passphrase as it needs it. Every command that changes the key rewrites `quantus-desktop-release-key.asc`: commit it.

The offline backup's `quantus-release-key-SECRET.asc` must always be the newest one: `create` writes it, and `rotate` writes a new one holding the new signing subkey, whose secret exists nowhere else. To work on the key, `gpg --import` that file. When done, and only once the offline backup holds the newest `quantus-release-key-SECRET.asc`, delete the secrets from the Mac with `gpg --delete-secret-keys <fingerprint>`. `extend` and `ci-secret` refuse when the signing subkey's secret is not on the Mac, so an older backup can never replace CI's working secret with an unusable one.

| When | Run |
|---|---|
| To see the key, its subkeys, their expiry, and whether the committed public key is current | `./manage_release_key.sh status` |
| The signing subkey expires within a few months | `./manage_release_key.sh extend`, then `ci-secret` |
| Routinely, or to stop using the current signing subkey | `./manage_release_key.sh rotate --backup <folder>`, replace the offline `quantus-release-key-SECRET.asc` with the one it writes, then `ci-secret` |
| The CI secret or a signing subkey leaked | `./manage_release_key.sh revoke-subkey <its fingerprint>`, then `rotate --backup <folder>` as above, then `ci-secret` |
| The main key's secret is lost or leaked | `./manage_release_key.sh revoke-key <quantus-release-key-REVOKE.rev>`, then `create` a new key and announce its fingerprint |
| There is no release key yet | `./manage_release_key.sh create --backup <folder>`, move the two files it writes to offline storage, then `ci-secret` |

`ci-secret` sends only the newest valid signing subkey to `DESKTOP_RELEASE_GPG_KEY` and asks you to paste the passphrase for `DESKTOP_RELEASE_GPG_PASSPHRASE`. It needs `gh` signed in to an account that can change the repository's secrets.

After a revocation, post the new public key wherever the old one is posted. Older releases still check out against it as long as the subkey that signed them expired rather than being revoked.

The release job refuses to sign when the subkey it holds is revoked or expired in the committed public key, or belongs to another key.
