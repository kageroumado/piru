# Security Policy

Piru runs on iPhone, iPad, Apple Watch, Mac and Android. Your dose journal lives on your device, and there
is no account. Piru's own backups, sync between your devices and sharing with other people are each opt-in
and end-to-end encrypted. Two things here are worth protecting, and they're unusual for an app of this kind:
the **privacy** of a record of controlled-substance use, and the **integrity** of pharmacology data that
people act on. Reports on either are welcome.

## Reporting a vulnerability

Please report security and privacy issues **privately**, not as public GitHub issues:

- Use GitHub's [private vulnerability reporting](https://github.com/kageroumado/piru/security/advisories/new)
  (Security → Advisories → "Report a vulnerability"), or
- Reach out to [@kageroumado on X](https://x.com/kageroumado).

Include a description, the affected version (Settings shows it), and reproduction steps. We aim to
acknowledge within a few days. Once a fix ships, we're happy to credit you — or keep you anonymous, your call.

An issue in the sync relay's own code goes to
[piru-relay](https://github.com/kageroumado/piru-relay/security/advisories/new). Never test against
`relay.kagerou.glass`: run a relay of your own.

## What leaves the device

Piru has no analytics and no crash reporting. By default sync uses `relay.kagerou.glass`. Under
Settings → Devices & Backup → Your Devices you can select a trusted HTTPS relay on each device.
Test Connection sends an unsigned GET to `/v1/health` on the address you enter, even with sync off.
The test checks compatibility, not the operator's identity or retention policy. The operator sees
your network address, delivery metadata and the pairing information listed below. Journal contents
stay encrypted. Changing servers does not move pending messages. Sync all devices first, turn sync
off everywhere, select the same relay on all devices and re-enable sync. People you share with also
need the same relay. Custom servers must support host-bound auth v2. They receive no push token,
so open the app to pick up pending changes.

| What | When | Where it goes |
|---|---|---|
| Journal changes, your profile name and photo | Sync or sharing is on | Sealed on the device, through the relay, to the devices you chose. The relay cannot read them; what it can see is in [its README](https://github.com/kageroumado/piru-relay#what-the-relay-sees) |
| A new device's name, platform and public keys, and the journal's id | While you add a device with a code | The relay, which can read them and deletes them after 10 minutes |
| A push token | Sync is on, on an Apple device using the default relay | The relay, so Apple can wake the app when a change arrives |
| The journal's id, its list of devices and the key that lets your other Apple devices join | From when sync is first on, until Remove This Device or Delete Everything | iCloud Keychain, which carries it to devices on your Apple Account |
| An encrypted backup file | You turned one of Piru's backups on | iCloud Drive, a folder you picked, or the device's own backup |
| The key to those backups, unless you chose a passphrase | You turned one of Piru's backups on, on an Apple device | iCloud Keychain |
| The journal file as it is | Your device backs itself up (iCloud Backup, a computer) and Settings ▸ Devices & Backup ▸ Device Backup is set to Journal | That backup. Encrypted Journal and Nothing keep it out |
| Favorites and recent substances, and doses logged on the watch | You use the Apple Watch app | Between the iPhone and its paired watch |
| A place search, your coordinates for Current Location, and map tiles | You add a place to an entry, or open an entry that has one | Apple Maps |
| The skin catalog and what you own | Every launch of an App Store build | The App Store |
| A request for the release list, with nothing about you in it | Android, at most once a day, until you turn off Settings ▸ Check for Updates | GitHub |

## Scope — what matters most

- **Anything that moves journal data off the device beyond the table above.** A path that sends dose
  history, timestamps, location, or health data to the network, a system log, the pasteboard, or another
  app *without the user asking* is the most serious class of bug here.
- **Weaknesses in sync and sharing.** Each message is sealed on the device with ChaCha20-Poly1305 under
  a fresh key, and that key is wrapped to each receiving device with HPKE. A device's keys stay in its
  own Keychain and are never synced to another device. In scope: a way for the relay or the network to read or change
  journal data, or to learn who is behind a mailbox; a way to join a journal without its code and check
  words, or to keep receiving after being removed; a person who was shared only some sessions reading
  more; sharing that continues after Stop Sharing.
- **Weaknesses in the encrypted-backup path.** Backups are AES-256-GCM, with a random key held in the
  iCloud Keychain on Apple devices, or a key derived from a passphrase (PBKDF2-HMAC-SHA256, 600,000 rounds). A backup
  that's weaker than advertised — recoverable without the key, leaking plaintext, nonce reuse, a broken or
  bypassable KDF — is in scope.
- **Ways around App Lock, the decoy journal and Seal When iPhone Locks.** Opening Piru without Face ID or
  the Piru passcode; reaching the real journal from the decoy without the real passcode; anything on the
  device (a file, a notification, a widget, a backup) that shows a decoy passcode exists; journal files
  that stay readable on a locked iPhone with sealing on.
- **Data integrity that could cause physical harm.** Because people dose based on what Piru shows, a defect
  that makes it silently display a *wrong and dangerous* value is a safety issue, not merely a bug: an
  interaction rule that fails to fire for a genuinely dangerous pair, a dose ladder off by an order of
  magnitude, a half-life or PK curve that badly under-reports how much is still active. Report these like a
  vulnerability and we'll fast-track them.
- **Links, codes and files from outside.** `piru://` URLs (`DeepLink.decode`), pairing links
  (`https://kagerou.glass/piru/pair#…`), device links (`piru://sync-join`), QR codes, Shortcuts actions, and imported journals and backups are
  all external input. One that crashes the app, corrupts the store, navigates somewhere it shouldn't, or
  pairs a person or adds a device without the user confirming is in scope.

## Not a security boundary, and not medical advice

Piru's models are **estimates, not measurements.** A "cleared" curve or an absent interaction warning is not
a guarantee of safety — the app can't know your physiology, the real contents or purity of what you took, or
an interaction no source has documented yet. Don't treat it as a safety authority or a substitute for a
clinician, a test kit, or poison control. This is by design and stated throughout the app; it isn't a bug.

## Supported versions

The latest release on each platform (the App Store and TestFlight, the Mac download, the Android download)
and `main` receive fixes.
