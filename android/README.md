# privacy-sweep - Android

Android also sandboxes apps and, on modern versions, encrypts storage by default (file-based
encryption tied to your lock screen). So most of the history below sits under `/data/data`, which a
normal app cannot read. There is **no full auto-wipe script for a stock, non-rooted phone.**

Two things are possible without rooting:

1. **Manual clears from Settings** (works on every phone) - the table below.
2. **A helper script over `adb`** (Android Debug Bridge) for the handful of things Google exposes to
   a connected computer. It is included as
   [clear-adb.sh](clear-adb.sh) and is intentionally
   modest, because Android only lets `adb` reach app caches and a few user-space bits, not the
   protected databases.

## What Android keeps, and how you clear each one

| Store | What it holds | How to clear it |
| --- | --- | --- |
| App cache | Thumbnails, downloaded content per app | Settings > Apps > (app) > Storage & cache > Clear cache |
| Chrome / browser | History, cookies, cached pages | Chrome > (three dots) > Delete browsing data |
| Downloads | Files you downloaded | Files app > Downloads > select > delete |
| Photo trash | Deleted photos, kept ~30-60 days | Google Photos > Collections > Trash > Empty trash (Samsung: Gallery > Recycle bin) |
| Gallery `.thumbnails` | Image preview cache on storage | Delete the `.thumbnails` folder in internal storage via the Files app |
| Maps / Location history | Places you've been | Google Maps > your photo > Your Timeline > settings > delete |
| Keyboard learned words | Typed personal words | Settings > System > Languages & input > (keyboard) > clear learned words / dictionary |
| Ad ID | Cross-app tracking identity | Settings > Privacy/Security > Ads > Delete advertising ID |

## The adb helper (optional)

Enable **Developer options** (Settings > About phone > tap Build number 7 times), turn on **USB
debugging**, connect the phone, then from a computer with Android platform-tools installed:

```bash
cd android
chmod +x clear-adb.sh
./clear-adb.sh --dry-run     # list what it would do
./clear-adb.sh               # ask, then clear app caches + trim logcat
```

It clears per-app caches and the running log buffer (`logcat -c`). That's the honest ceiling for
non-rooted access.

Android TV and Google TV sets have a separate report,
[android-tv/audit-tv.sh](../android-tv/audit-tv.sh). It lists packages and flags known
telemetry, ad, and content-row names. It does not disable anything, and it is not part of
`clear-all`.

## Permission report (optional, removes nothing)

[audit-usage.sh](audit-usage.sh) reports whether Digital Wellbeing and the Samsung and
Google usage-stats packages are installed, and how many lines `dumpsys usagestats`
returned. It does not print usage events and it does not disable anything.

[audit-permissions.sh](audit-permissions.sh) asks the phone, over `adb`, which apps hold the
permissions that can read or interrupt a lot of what you do: accessibility services, device
admin, SMS, call log, notification listeners, and drawing over other apps. Third-party apps
whose installer is not the Play Store are flagged. It does not uninstall or disable anything.

```bash
./audit-permissions.sh            # print the report
./audit-permissions.sh --dry-run  # same report; there is nothing to apply
```

## Bloat report (optional, removes nothing)

Phones ship with system apps from the maker, the carrier, Google, and partners like
Facebook. Many of them collect data or run in the background, and a normal uninstall
can't touch them.

[audit-bloat.sh](audit-bloat.sh) lists what's installed on your phone over `adb` and
checks it against the Universal Debloat List from
[UAD-ng](https://github.com/Universal-Debloater-Alliance/universal-android-debloater-next-generation)
(Universal Android Debloater Next Generation). That list covers about 5,400 packages.
For each match you get UAD-ng's safety rating and a one-line description:

| Rating | What it means |
| --- | --- |
| Recommended | Safe to remove for most people. |
| Advanced | Can break a feature you might use. Read the description first. |
| Expert | Can break core features. Hidden unless you pass `--all`. |
| Unsafe | Can stop the phone from booting. Hidden unless you pass `--all`. |

```bash
./audit-bloat.sh                  # downloads the current list, then reports
./audit-bloat.sh --all            # also show Expert and Unsafe matches
./audit-bloat.sh --list FILE      # use a uad_lists.json you downloaded yourself
```

It needs `python3`, plus `curl` unless you pass `--list`. It removes and disables
nothing. To act on the report, use UAD-ng itself. It can back up and restore, and
it knows which packages depend on each other. Removing the wrong system package by
hand can leave a phone stuck at boot.

The list isn't stored in this repo. UAD-ng is GPL-3.0 and this repo is MIT, so the
script downloads the list from the same GitHub address UAD-ng's app uses, each time
it runs. The report prints that address and a SHA-256 of the file it used. If the
download fails, the script stops instead of reporting a clean phone.

## The one that matters most

Before selling or handing on the phone: **Settings > System > Reset options > Erase all data
(factory reset).** Because storage is encrypted, the reset discards the key and makes the whole
contents unrecoverable at once, the same idea as iOS. Set a strong lock screen (PIN 6+ digits or a
passphrase) and that key protects everything above while the phone is locked.
