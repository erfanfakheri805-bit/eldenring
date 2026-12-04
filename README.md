# THE LAST HUNTER — Playable Vertical Slice

A real, running Godot 4 project: third-person movement, a basic follow
camera, touch controls, and three placeholder enemies ("The Lost") with a
simple Idle → Chase → Attack AI. Capsule shapes stand in for Kael and the
enemies — no 3D art exists yet; see the full design document for what those
should eventually become.

**Honesty check:** this was written without a Godot install available to
test it in, so treat it as a strong first draft, not a guaranteed
one-shot build. Likely rough edges are listed under Troubleshooting.

## Try it locally
1. Install [Godot 4.3](https://godotengine.org/download) (standard build).
2. Open this folder as a project (point Godot at `project.godot`).
3. Press Play. Drag on the left half of the screen to move; the buttons on
   the right are Attack and Dodge.

## Build a signed APK via GitHub Actions
1. Push this project to a GitHub repo (project.godot at the repo root).
2. Generate a release keystore if you don't already have one:
   ```
   keytool -genkeypair -v -keystore release.keystore -alias thelasthunter -keyalg RSA -keysize 2048 -validity 10000
   ```
3. Base64-encode it:
   - Linux/macOS: `base64 release.keystore -w 0`
   - Windows: run the same command from Git Bash
4. In the repo: **Settings → Secrets and variables → Actions**, add three
   repository secrets:
   - `RELEASE_KEYSTORE_BASE64` — the output of step 3
   - `RELEASE_KEYSTORE_USER` — the alias you chose (`thelasthunter` above)
   - `RELEASE_KEYSTORE_PASSWORD` — the password you set when generating it
5. Push to `main`, or trigger it manually from the **Actions** tab
   ("Build Signed Android APK" → Run workflow).
6. When the run finishes, open it and download `TheLastHunter-apk` from
   **Artifacts**.

## Troubleshooting a first run
- **"Invalid Android SDK path" / missing build-tools:** the `barichello/godot-ci`
  image is supposed to have this pre-configured. If it still errors, make
  sure the image tag and `GODOT_VERSION` in the workflow match exactly.
- **Export fails on a missing/invalid option in `export_presets.cfg`:** the
  included file is a minimal starting preset, not a full export of every
  possible field. Easiest fix — open the project once in the real Godot
  editor, go to Project → Export → Android, click "Export Project" once
  (it rewrites the file with every current field filled in), commit that,
  and re-run the workflow.
- **Signing fields not taking effect:** confirm `export_presets.cfg` still
  has the three empty `keystore/release*` lines — some Godot editor
  versions drop them if you open the Export dialog without a keystore
  configured. Re-add them by hand if that happens.
- **Keystore password has special characters:** the CI step inserts it
  into a `sed` command; characters like `#` or `&` can break that. Simplest
  fix is a password without symbols, or ask for the workflow step to be
  adjusted to avoid `sed` entirely.

## What's next
This matches §14 of the full design document (the MVP slice) at its very
first, "hello world" stage — movement, one enemy type, basic combat. Natural
next steps: a real hitbox/hurtbox system (§4 of the design doc) instead of
attack-range checks, swapping the capsules for real character art, and the
first mini-boss (The Hollow Huntsman).
