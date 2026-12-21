# Screon Privacy Policy

_Last updated: 2026-12-21_

Screon is a Screen Sharing (RFB/VNC) client for iPhone and iPad. It is open source; you can check everything below in
this repository.

## What Screon collects

**Nothing.** Screon has no account, no analytics, no advertising, no crash reporting and no server of its own. The
developer receives no data from the app.

## What stays on your device

- **Saved computers** (name, host name or address, port, user name) are stored in a file inside the app's own
  container on your device.
- **Passwords** are stored only in the iOS Keychain, readable only while the device is unlocked and never synced to
  other devices.
- **Pairings**: a key that identifies this device (in the Keychain, never synced) and the public keys of paired Macs.
- **Settings** (quality, display, touch and clipboard modes) are stored in the app's preferences on your device.

Deleting the app removes the saved computers and settings. iOS may keep Keychain items after an app is deleted, so to
erase a password, delete its saved computer in Screon first (this removes the password from the Keychain).

## Network access

Screon connects only to the computer you choose, using the RFB protocol on your network (Local Network permission).
It uses Bonjour to find Macs with Screen Sharing turned on nearby. Screen images, keystrokes, pointer events and
clipboard contents travel directly between your device and that computer and are not sent anywhere else.

RFB does not encrypt the screen, keystrokes or clipboard. Use Screon on a network you trust, or over a VPN or SSH
tunnel.

With the optional Mac helper, Screon Link, a paired Mac is reached through an encrypted connection between your device
and that Mac. Sending saved computers to another of your devices also goes directly between the two devices, encrypted;
passwords are included only if you choose so.

## Camera

Screon uses the camera only while you scan a halo to pair. Frames are processed on the device to read the code and are
never stored or sent anywhere.

## Clipboard

Screon reads the iOS clipboard only to send its contents to the connected computer when clipboard sharing is used,
and writes to it only text that you copy on that computer.

## Children

Screon is not directed at children and collects no data from anyone.

## Contact

Questions or concerns: open an issue at <https://github.com/ledhcg/screon/issues>.
