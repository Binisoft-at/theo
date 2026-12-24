# Theo – Binisoft setup

| | |
| --- | --- |
| App Store name | **Theo - Your Task Buddy** |
| Home-screen name | Theo |
| GitHub repo | `Binisoft-at/theo` (private) |
| Bundle ID (iOS + macOS) / SKU | `at.binisoft.theo` |
| Watch app bundle ID | `at.binisoft.theo.watchkitapp` (ships inside the iOS app, no extra App Store record) |
| Widgets bundle ID (iOS + macOS) | `at.binisoft.theo.widgets` (Home Screen, Lock Screen, Control Center, Mac desktop) |
| Watch complications bundle ID | `at.binisoft.theo.watchkitapp.widgets` (ships inside the watch app) |
| Own iCloud container | `iCloud.at.binisoft.theo` |
| Shared iCloud container | `iCloud.at.binisoft.shared` (already exists, just tick it) |
| Shared App Group | `group.at.binisoft.shared` (already exists, just tick it) |
| Shared keychain group | `$(AppIdentifierPrefix)at.binisoft.shared` (no portal step) |

Extensions follow `at.binisoft.theo.<extension>`, each with App Groups ticked. All
identifiers are defined in [`Config/Base.xcconfig`](../Config/Base.xcconfig).

## 1. Apple Developer portal

1. https://developer.apple.com/account/resources/identifiers/list → blue **+** → **iCloud Containers**
   → **Continue** → Description `Theo`, Identifier `iCloud.at.binisoft.theo` → **Continue** → **Register**.
2. **+** → **App IDs** → **Continue** → **App** → **Continue** → Description `Theo`, Bundle ID
   **Explicit** `at.binisoft.theo` → tick **App Groups**, **iCloud** (with CloudKit) and
   **Push Notifications** (used by CloudKit sync) → **Continue** → **Register**.
3. Click **Theo** (`at.binisoft.theo`) in the list:
   - **App Groups** → **Configure** → tick `group.at.binisoft.shared` → **Continue**
   - **iCloud** → **Configure** → tick `iCloud.at.binisoft.theo` **and** `iCloud.at.binisoft.shared` → **Continue**
   - **Save** (top right) → **Confirm**
4. Watch app: back to the list → **+** → **App IDs** → **Continue** → **App** → **Continue** →
   Description `Theo Watch`, Bundle ID **Explicit** `at.binisoft.theo.watchkitapp` → tick
   **App Groups**, **iCloud** (with CloudKit) and **Push Notifications** → **Continue** → **Register**.
   Then click **Theo Watch** in the list and configure it exactly like step 3 (same App Group,
   same two containers) → **Save** → **Confirm**.

### Widgets: only if a TestFlight upload stops at signing

The widgets (`at.binisoft.theo.widgets`) and the watch complications
(`at.binisoft.theo.watchkitapp.widgets`) are registered by the TestFlight run itself (automatic
signing with the API key). Only if a run fails at signing with a message about these IDs or
their App Group ("No profile for…", "doesn't include the App Groups capability"), register them
by hand once, then run TestFlight again:

1. https://developer.apple.com/account/resources/identifiers/list → blue **+** → **App IDs** →
   **Continue** → **App** → **Continue** → Description `Theo Widgets`, Bundle ID **Explicit**
   `at.binisoft.theo.widgets` → tick **App Groups** → **Continue** → **Register**.
2. Click **Theo Widgets** in the list → **App Groups** → **Configure** → tick
   `group.at.binisoft.shared` → **Continue** → **Save** (top right) → **Confirm**.
3. Back to the list → **+** → **App IDs** → **Continue** → **App** → **Continue** → Description
   `Theo Watch Widgets`, Bundle ID **Explicit** `at.binisoft.theo.watchkitapp.widgets` → tick
   **App Groups** → **Continue** → **Register**.
4. Click **Theo Watch Widgets** in the list → **App Groups** → **Configure** → tick
   `group.at.binisoft.shared` → **Continue** → **Save** → **Confirm**.
5. https://github.com/Binisoft-at/theo/actions/workflows/testflight.yml → **Run workflow** →
   **Run workflow**.

The widgets need no iCloud and no push: Theo writes a small summary of today's page into the
App Group (`Theo/widget-snapshot.json`), and the widgets read only that.

## 2. App Store Connect

1. Old record first: https://appstoreconnect.apple.com/apps → old Theo (`com.erblinkastrati.theo`)
   → **App Information** → Name `Theo Legacy` → **Save**. This frees the real name.
2. **Apps** → **+** → **New App** → platforms **iOS** + **macOS** → Name `Theo - Your Task Buddy`
   → Bundle ID `at.binisoft.theo` → SKU `at.binisoft.theo` → User Access **Full Access** → **Create**.
3. New app → **TestFlight** → **Internal Testing** → **+** → group `Binisoft Team` → **Create**
   → turn **Automatic Distribution** on → add the testers.
4. Once the first `at.binisoft.theo` build is on TestFlight, delete the old record
   (old app → **App Information** → scroll down → **Remove App**).

## 3. GitHub

1. Repo: `Binisoft-at/theo`, private. If you're moving the existing repo: Settings → **Transfer
   ownership** → `Binisoft-at`, name `theo`.
2. **Repository** secrets (Settings → Secrets and variables → Actions → **New repository secret**),
   all from the team key "Binisoft CI" (Admin). Org secrets don't reach private repos on GitHub Free.
   - `APPLE_TEAM_ID`
   - `ASC_KEY_ID`
   - `ASC_ISSUER_ID`
   - `ASC_KEY_P8`: the whole `.p8` file, including the BEGIN/END lines

## 4. CloudKit schema (before the first syncing TestFlight build)

TestFlight builds use the Production environment, so it needs the schema first.

1. Needs the repository secret `CLOUDKIT_MANAGEMENT_TOKEN` once. If it's missing:
   https://icloud.developer.apple.com → pick the Binisoft team → **Settings** → **Tokens & Keys**
   → **+** next to *Management Tokens* → name `Theo CI` → **Create** → copy it → GitHub repo →
   Settings → Secrets and variables → Actions → **New repository secret**.
2. https://github.com/Binisoft-at/theo/actions/workflows/cloudkit-schema.yml → **Run workflow**
   → **Run workflow**. It imports `cloudkit/schema.ckdb` into Development (about a minute).
3. https://icloud.developer.apple.com → **CloudKit Database** → container `iCloud.at.binisoft.theo`
   → environment **Development** → **Deploy Schema Changes…** → **Deploy**. The run's summary
   repeats this step.

Running a Debug build from Xcode once also works instead of step 2: it pushes the full schema
on first launch (`Persistence.initializeCloudKitSchemaIfNeeded`).

### Schema changes

Whenever `cloudkit/schema.ckdb` gains fields (like the estimates, matrix, reminders,
subprojects and planned-day fields), run step 4 again (CloudKit schema workflow → Deploy Schema Changes) before
installing a build that uses them. Otherwise the new fields can't sync in Production.

## 4a. Mail and Claude (in the app, on one device)

Everything below is typed into Theo itself and syncs to your other devices through iCloud
(passwords and the key through the iCloud Keychain). Nothing goes into this repository. On
another device the passwords and the key usually arrive a few minutes after the settings;
Theo starts sorting there on its own once they're in. If a mail server says the password is
wrong, Theo stops trying it on its own (many failed logins can get an account locked) until you
check mail yourself (pull down on Mail on iPhone and iPad, **Check Mail** or ⌘R on the Mac)
or type a new one. If it turns the login down for another reason, Theo shows the server's
words and tries again a few hours later.

**Gmail** (needs 2-Step Verification on the Google account):
1. https://myaccount.google.com/apppasswords → App name `Theo` → **Create** → copy the
   16-letter password.
2. Theo → Settings → Connections → Mail → **Add Account…** → Gmail → your Gmail address and that
   password → **Check & Save**.

**GMX**: https://www.gmx.net → sign in → **E-Mail** → **Einstellungen** → **POP3/IMAP Abruf** →
tick **POP3 und IMAP Zugriff erlauben** (older accounts: **E-Mails über externe Programme
verwalten**) → **Speichern**. If the account has two-factor
sign-in, make an app password under **Sicherheit** → **Anwendungsspezifische Passwörter**. In
Theo: **Add Account…** → GMX → address and password → **Check & Save**.

**web.de**: https://web.de → sign in → **E-Mail** → **Einstellungen** → **POP3/IMAP Abruf** →
tick **POP3 und IMAP Zugriff erlauben** → **Speichern** (app password as for GMX). In
Theo: **Add Account…** → web.de.

**Own domain**: **Add Account…** → Other → address, password, the IMAP server your host names
(port 993) and, if you like, the address of its webmail for Respond.

**Claude**:
1. https://platform.claude.com → sign in → **Settings** → **Billing**: add credit (a few euros
   last a long while; each mail costs a fraction of a cent to a cent).
2. **API Keys** → **Create Key** → name `Theo` → copy it.
3. Theo → Settings → Connections → Claude → paste the key into the field that shows `sk-ant-…` →
   **Save & Check Key**, then pick one under **Model** (it reads "Choose a model" until you do).
4. Optional: **Settings** → **Limits** in the Console caps the monthly spend.

The mails' text and the titles of open tasks go to Anthropic to be read; Anthropic doesn't
train on API data. Remove an account or the key in the same settings to stop.

## 5. Release

- https://github.com/Binisoft-at/theo/actions/workflows/testflight.yml → **Run workflow** →
  **Run workflow** (or push a `v*` tag). Signing is automatic through the API key, the build
  number is the workflow run number, and the iOS build carries the watch app. The builds show up
  in TestFlight about 10–20 minutes after the run finishes.
- Once they're there, delete the old record (section 2, step 4).
- Each run on GitHub's Macs revokes the throwaway development certificate it created, because
  fresh runners can't keep one. A self-hosted Mac ([self-hosted-runner.md](self-hosted-runner.md))
  keeps a single certificate instead.
  If a run still fails with "maximum number of certificates", revoke the leftover CI
  certificates once: https://developer.apple.com/account/resources/certificates/list → each
  **Development** certificate created by the API key (not your personal ones) → **Revoke**.
- **Actions → CI** runs on every push to `main` and on PRs: TheoCore unit tests plus iOS,
  watchOS and macOS builds. Add `[screenshots]` to a commit message to also get screenshots.

## Data rules

- Theo's data lives only in `iCloud.at.binisoft.theo` (SwiftData `.private(...)`,
  `groupContainer: .none`), on every device including the watch, which syncs on its own. The shared container is for small cross-app events and summaries,
  never Theo's schema.
- The widgets' summary of today's page (open count, Power Hours, the next tasks' titles) sits in
  the shared App Group under `Theo/widget-snapshot.json`, on each device; each app writes its
  own (the watch too). The task store itself never moves there.
- Data in the old `iCloud.com.erblinkastrati.theo` container doesn't move. To carry open tasks
  over: old app → Today → ⋯ → Share as Text, then new app → Today → ⋯ → Import from Notes.
