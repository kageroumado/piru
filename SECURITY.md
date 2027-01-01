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

Piru has no analytics and no crash reporting. It talks to two servers of ours: the sync relay, once you
turn on sync or open Add Someone, and the share server, once you make a public web link. The rest of this
list is Apple's or GitHub's services, copies you asked for, and apps you let read Piru.

Settings ▸ Devices & Backup ▸ Server replaces our relay with one you run. "The relay" below is then
yours, and Piru sends ours nothing; public web links then go to the share server you name there, or
nowhere until you name one.

| What | When | Where it goes |
|---|---|---|
| Journal changes, your profile name and photo | Sync or sharing is on | Sealed on the device, through the relay, to the devices you chose. The relay cannot read them; what it can see is in [its README](https://github.com/kageroumado/piru-relay#what-the-relay-sees) |
| A new device's name, platform and public keys, and the journal's id | While you add a device with a code | The relay, which can read them and deletes them after 10 minutes |
| A push token | Sync is on, on an Apple device, through our relay | The relay, so Apple can wake the app when a change arrives. A relay you run gets none |
| The journal's id, its list of devices and the key that lets your other Apple devices join, under your server's address when you run your own | From when sync is first on, until Remove This Device or Delete Everything | iCloud Keychain, which carries it to devices on your Apple Account |
| An encrypted backup file | You turned one of Piru's backups on | iCloud Drive, a folder you picked, a WebDAV server you named, or the device's own backup |
| The user name and password of that server | You turned on Encrypted on Your Server | That server, with each request, over https only. A redirect to another address is refused |
| The key to those backups, unless you chose a passphrase | You turned one of Piru's backups on, on an Apple device | iCloud Keychain |
| The journal file as it is | Your device backs itself up (iCloud Backup, a computer) and Settings ▸ Devices & Backup ▸ Device Backup is set to Journal | That backup. Encrypted Journal and Nothing keep it out |
| Favorites and recent substances, and doses logged on the watch | You use the Apple Watch app | Between the iPhone and its paired watch |
| A place search, your coordinates for Current Location, and map tiles | You add a place to an entry, or open an entry that has one | Apple Maps |
| The skin catalog and what you own | Every launch of an App Store build | The App Store |
| A request for the release list, with nothing about you in it | Android, at most once a day, until you turn off Settings ▸ Check for Updates | GitHub |
| A snapshot of one session: what the link's sheet listed, under the names you see | You make or update a public web link (Share Session ▸ Public Web Link), and while its session is live with Auto-Update on | The share server (piruapp.com, or yours), sealed on the device with AES-256-GCM and padded to one of three sizes. The key is in the link after `#`, which a browser never sends. The server keeps the sealed snapshot, the SHA-256 of the link's manage token, its expiry, the UTC day the link was made, the UTC hour it was last written, and for a link that lasts while viewed the UTC day it was last viewed, never a finer time or a count. Anyone with the link can read the session. Delete Link removes it from the server |
| Each request to piruapp.com: its address, time and path | Whenever a public link is made, updated, deleted or opened | Cloudflare, which fronts piruapp.com. The key is not in the path |
| What an agent's grant lets it read, and the writes it asks for | Piru for Mac, after you turn on Settings ▸ AI & Agents ▸ Let Agents on This Mac Connect and give that agent a token | The agent app on this Mac, through `piru-mcp` or, if you turn it on, HTTP on 127.0.0.1. The agent may send what it reads to its AI provider, under that provider's policy. Every call is in the grant's activity log |
| What a Piru read action returns | A shortcut runs one, with Settings ▸ AI & Agents ▸ Shortcuts allowing it | The shortcut, which can pass it to any app or service it uses |

## Scope — what matters most

- **Anything that moves journal data off the device beyond the table above.** A path that sends dose
  history, timestamps, location, or health data to the network, a system log, the pasteboard, or another
  app *without the user asking* is the most serious class of bug here.
- **Weaknesses in sync and sharing.** Each message is sealed on the device with ChaCha20-Poly1305 under
  a fresh key, and that key is wrapped to each receiving device with HPKE. A device's keys stay in its
  own Keychain and are never synced to another device. In scope: a way for the relay or the network to read or change
  journal data, or to learn who is behind a mailbox; a way to join a journal without its code and check
  words, or to keep receiving after being removed; a person who was shared only some sessions reading
  more; sharing that continues after Stop Sharing; a request signed for one relay that another relay accepts; a
  device set to its own server that sends anything to ours.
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
- **Public web links.** A snapshot is sealed on the device and its key stays in the link's fragment. In
  scope: a way for the share server, Cloudflare or the network to read a snapshot or tie it to a person; a
  snapshot holding anything its sheet left out (notes, background medications, heart rate, a hidden or
  relabeled name, a dose's own note, tags, place, time zone or any id); a link that keeps answering after
  its server confirmed Delete Link; an update or deletion sent while the decoy journal shows; another
  person's link updated or deleted without its manage token.
- **The agent interface.** Grants are per agent, stored on this Mac only, with only a hash of each token.
  In scope: a token reading past its grant's scopes or lookback, or reading a linked person's journal, or
  the real journal while the decoy shows; a write that skips the approval its grant requires, or saves
  something other than what the approval showed; reaching the socket or the HTTP port from another user on
  the Mac or from a web page; an answer while Piru is locked that the grant did not allow.
- **Links, codes and files from outside.** `piru://` URLs (`DeepLink.decode`), pairing links
  (`https://kagerou.glass/piru/pair#…`, `https://piruapp.com/pair#…`), device links (`piru://sync-join`), QR codes, Shortcuts actions, and imported journals and backups are
  all external input. One that crashes the app, corrupts the store, navigates somewhere it shouldn't, or
  pairs a person or adds a device without the user confirming is in scope. So is any MCP request or HTTP
  request to the agent interface that crashes Piru or gets an answer without a valid token.

## Not a security boundary, and not medical advice

Piru's models are **estimates, not measurements.** A "cleared" curve or an absent interaction warning is not
a guarantee of safety — the app can't know your physiology, the real contents or purity of what you took, or
an interaction no source has documented yet. Don't treat it as a safety authority or a substitute for a
clinician, a test kit, or poison control. This is by design and stated throughout the app; it isn't a bug.

## Supported versions

The latest release on each platform (the App Store and TestFlight, the Mac download, the Android download)
and `main` receive fixes.
