# SillyDev — iOS app for the Silly Development panel

A native SwiftUI iPhone app (iOS 16+) for managing your Silly Development
servers from your phone. No Mac needed: GitHub Actions builds the IPA,
you sign it with your online signer, and install it on your iPhone —
the same flow as the Facet fork.

## Features (v2.0)

Bottom tabs matching the SillyDev mobile web: **Home / Servers / Databases / Billing**,
dark purple theme throughout.

- **Home dashboard**: account greeting, credit balance, server counts
  (total/running/offline), quick actions, recent servers
- Sign in with a panel API key (`sdevc_…`), stored in the iOS Keychain
- **Servers**: status, live resources (CPU/RAM/disk/network + sparklines),
  power actions (start/stop/restart/kill), live console (websocket + REST
  fallback) with command input
- **Create server** (free): runtime/version picker from the panel's
  server-creation options; paid servers via Billing checkout
- File manager: browse, view/edit, rename, delete, create folders/files,
  compress/decompress/copy, chmod, download-from-URL (pull)
- Backups: create, restore, delete
- Schedules: create, enable/disable, run now, add/delete tasks
  (command/power/backup)
- Startup command + editable variables; rename server, change Docker
  image, reinstall, alert settings (email/webhook)
- Subusers: list, add by email, edit permissions, remove
- Addresses (allocations): add, make primary, notes, delete
- Server activity + history charts
- **Databases**: list/create/delete (MariaDB/Postgres/Valkey), connection
  details + copy, rotate password, read-only login, backups
  (create/restore/pin/download-share), plan upgrades
- **Billing**: balance + on-its-way, paid plans with monthly/yearly toggle,
  order/upgrade via Stripe Checkout in Safari (no card details in-app),
  subscriptions cancel/resume/interval/plan change, credit activity
  history/pending
- **Account** (from Home): profile, activity, sessions, email preferences,
  folders, monitoring projects (read-only overview/issues/metrics/events),
  sign out / change API key

## How it works (the short version)

```
Windows laptop ──push──▶ GitHub repo ──Actions (macOS runner)──▶ unsigned SillyDev.ipa
                                                                      │
iPhone ◀──install── signed IPA ◀── online signer (your cert + profile, Bundle ID box BLANK)
```

The app's bundle ID is already set to **`app.kumquat2515.spinach8011`** in
`project.yml`, so it matches your provisioning profile and the signer's
Bundle ID box stays **blank**. If you ever get a different cert/profile,
change `PRODUCT_BUNDLE_IDENTIFIER` in `project.yml` to the bundle ID on
that profile, push, and rebuild.

---

## Step-by-step (Windows + iPhone, no Mac)

### 1. Create an API key in the panel

1. Log in to the Silly Development panel in your browser.
2. Go to **Account → API keys** (top-right account menu).
3. Create a new key, give it a name like `SillyDev iPhone`, and copy it.
   It starts with `sdevc_`. **It is only shown once** — paste it somewhere
   safe for now (you'll put it in the app in step 6).
4. If the panel asks which permissions/servers the key can access, allow
   the servers you want to manage from the app.

**Test the key first in PowerShell** (optional, but it proves the key works
before you blame the app). Open PowerShell and run this, replacing
only the key with yours:

```powershell
Invoke-RestMethod -Uri "https://sillydev.co.uk/panel/api/client" -Headers @{
    Authorization = "Bearer sdevc_PASTE_YOUR_KEY_HERE"
    Accept        = "application/json"
}
```

- You should get back a list of your servers. 
- `401` = the key is wrong/revoked. `403` = key lacks permission.
- Never share a screenshot or paste of this command with your real key in
  it, and never commit the key to GitHub.

### 2. Create the GitHub repo and push this folder

1. On [github.com](https://github.com), click **+ → New repository**.
2. Name it `sillydev-ios-app`, set it to **Private** (recommended), and do
   **not** tick "Add a README", ".gitignore" or a licence — this folder
   already has them, and ticking them causes a push conflict.
3. Click **Create repository**. Leave the page open; you need the repo URL.
4. On your laptop, open **PowerShell** in this folder (open the folder in
   File Explorer, then Shift + right-click → "Open PowerShell window here",
   or `cd` to it). Then run:

```powershell
cd C:\path\to\sillydev-ios-app
git init
git branch -M main
git add .
git commit -m "SillyDev iOS app"
git remote add origin https://github.com/YOUR-USERNAME/sillydev-ios-app.git
git push -u origin main
```

Replace `YOUR-USERNAME` with your GitHub username. If a browser window
pops up asking you to sign in to GitHub, do that — that's normal.

- `git` not recognised? Install **Git for Windows** from
  [git-scm.com](https://git-scm.com/download/win), then reopen PowerShell.
- "remote origin already exists"? You ran this before — skip the
  `git remote add` line and just push.

For later updates it's just:

```powershell
git add .
git commit -m "Describe the change"
git push
```

### 3. Download the built IPA from GitHub Actions

1. Open your repo on GitHub and click the **Actions** tab.
2. The **Build SillyDev IPA** workflow starts automatically on every push
   to `main`. Wait for the green tick (a few minutes). If nothing is
   running, click the workflow on the left → **Run workflow** → **Run
   workflow** to start it manually.
3. Click the finished (green) run, scroll to **Artifacts** at the bottom,
   and download **SillyDev-1.0**.
4. Unzip the downloaded file — inside is **`SillyDev.ipa`** (unsigned).

### 4. Sign the IPA with your online signer

Same as Facet:

1. Upload `SillyDev.ipa` to your online signer.
2. Add your certificate (`.p12`) and provisioning profile
   (`.mobileprovision`) and enter the cert password if it asks.
3. **Leave the Bundle ID box BLANK.** The app is already built with
   `app.kumquat2515.spinach8011` to match your profile. Typing a different
   bundle ID here is what causes "bundle ID mismatch" signing failures.
4. Sign, then download the signed IPA (or use the install link/QR code if
   your signer gives one).

### 5. Install on your iPhone

1. Open the signed IPA / install link on the iPhone and tap **Install**.
2. If iOS complains the app is already installed, or you get "Unable to
   Install" / "integrity could not be verified", **delete the old copy of
   SillyDev first**, then install again. (Deleting the app also deletes the
   saved API key, so you'll paste it again in step 6.)
3. If it says "Untrusted Developer": go to **Settings → General → VPN &
   Device Management**, tap your developer profile, and tap **Trust**.
4. If iOS asks for **Developer Mode**: **Settings → Privacy & Security →
   Developer Mode → On**, then restart the phone when prompted and confirm
   "Turn On" after it reboots.

### 6. Open the app and paste your API key

Open **SillyDev**, paste the `sdevc_…` key from step 1, and connect.
Your servers should load. The key is stored in the iOS Keychain on the
phone — it is not in the IPA and not in the GitHub repo.

---

## Building on a Mac instead (brief)

```bash
brew install xcodegen
xcodegen generate
open SillyDev.xcodeproj
```

Then pick your iPhone/simulator in Xcode and press Run. For a signed
build, set your team under **Signing & Capabilities**. The Xcode project
is generated from `project.yml`, so don't edit `SillyDev.xcodeproj` by
hand — edit `project.yml` and re-run `xcodegen generate`.

## Project layout

| Path | What it is |
| --- | --- |
| `project.yml` | XcodeGen spec: bundle ID, iOS 16 target, version 1.0 |
| `SillyDev/` | SwiftUI app source, `Info.plist`, `Assets.xcassets` (icon + accent colour) |
| `.github/workflows/build.yml` | Builds the unsigned IPA on a macOS runner |
| `.gitignore` | Keeps build output, IPAs and certs out of git |

## Troubleshooting

| Problem | What to check |
| --- | --- |
| **401 Unauthorized** in the app or PowerShell | Key copied wrong (missing characters, extra space), key revoked, or wrong panel. Create a fresh key in **Account → API keys** and paste it again. Test it in PowerShell (step 1) to separate key problems from app problems. |
| **403 Forbidden** | The key works but doesn't have permission for that server/action. Check the key's permissions/allowed servers in the panel, or create a new key with access. |
| **429 Too Many Requests** | You're being rate-limited. Wait a minute, don't hammer refresh/power buttons, then try again. |
| **Console won't connect** | Make sure the server is actually running (console needs a running server), you're on a network that isn't blocking websockets (try mobile data vs Wi-Fi, turn VPN off), and the panel itself loads in Safari. Close and reopen the console screen; if the panel was restarted, sign out/in to get a fresh console token. |
| **Signing fails / bundle ID mismatch** | The Bundle ID box in the signer must be **blank**, and your profile must be for `app.kumquat2515.spinach8011`. If your cert/profile is for a different bundle ID, change `PRODUCT_BUNDLE_IDENTIFIER` in `project.yml`, push, wait for a new build, and sign that IPA. |
| **"Integrity could not be verified" / app won't open** | Signing problem: expired/revoked cert or profile, or an old copy installed under a different profile. Delete the app, re-sign with a valid cert + profile, reinstall, and trust the profile (step 5). |
| **GitHub Actions build fails** | Actions tab → click the red run → click the red step to expand its log. The usual culprits: a Swift compile error (the log names the file and line), or a missing file that wasn't committed (`git status` on your laptop — anything untracked needs `git add` + commit + push). Fix, push again, and a new build starts automatically. |
| **No artifact to download** | The build didn't finish green, or you're looking at an old run. Open the latest run on `main`; the **SillyDev-1.0** artifact is at the bottom of a successful run. |
| **Push rejected / repo already has files** | You ticked README/.gitignore when creating the repo. Easiest fix: delete the repo on GitHub, recreate it empty (step 2), and push again. |

## Security notes

- Your API key is stored in the **iOS Keychain** on your phone only. It is
  never committed to git and never baked into the IPA.
- **Never commit** your API key, `.p12` certificate, `.mobileprovision`
  profile, or cert password. `.gitignore` blocks the cert/profile files,
  but it can't stop you pasting a key into a file — don't.
- Keep the GitHub repo **private**.
- Only upload your cert/profile to a signer you trust — whoever holds them
  can sign apps as you. If you think a key or cert has leaked, revoke the
  API key in the panel straight away and create a new one.
- Anyone with your API key can control your servers. Treat it like a
  password: no screenshots, no sharing, no pasting it into chats.
