# Daily Countdown Wallpaper for Windows

🌐 Landing page and video tutorial: <https://tsofnatmaman.github.io/AutoCustomBackgroundDesktop/>

> 🔁 **Prefer a picture that changes every day instead of a countdown?** Use the [`inspirational-quotes-spotlight` branch](https://github.com/TsofnatMaman/AutoCustomBackgroundDesktop/tree/inspirational-quotes-spotlight): pictures named `1.jpg`, `2.png`... are shown one per day, in order, round and round. Its README explains the rest.

Every day, the Windows desktop (and, if you want, the lock screen) shows your picture with a countdown to a date, such as "...עוד 12 ימים". The picture, date and text come from your fork of this repository, so you can change them on GitHub and every installed computer follows on its next run. When the date arrives, the app removes itself.

## Setting up an event

1. Fork this repository and create a branch for the event.

   **One branch = one event. Event branches are not meant to be merged.** Each branch holds its own picture, date and text, and stays separate: there is no need to open a pull request or merge it into `main`, even if GitHub suggests "Compare & pull request". For another event, create another branch. Keep the branch for as long as the app is installed somewhere, because installed computers update from it.

2. Open your fork's **Actions** tab and click **"I understand my workflows, go ahead and enable them."** GitHub disables all workflows on every new fork by default, so without this step nothing below will ever run.
3. Upload a picture to `backgrounds/`.
4. Edit `Src/config.json`:

   ```json
   {
     "system": { "taskName": "ChangeWallpaperEveryDay" },
     "github": {
       "username": "YourGitHubUser",
       "repository": "AutoCustomBackgroundDesktop",
       "branch": "main",
       "imagePath": "backgrounds/1.jpg"
     },
     "wallpaper": {
       "targetDate": "2026-12-31",
       "text": "...עוד {days} ימים",
       "time": "00:30",
       "targets": { "desktop": true, "lockScreen": false }
     }
   }
   ```

   | Key | Meaning |
   |---|---|
   | `system.taskName` | Name of the Windows scheduled task (the user's SID is appended). |
   | `github.*` | Where the app downloads updates from. Filled in automatically on push. |
   | `github.imagePath` | The picture, relative to the repository root. |
   | `wallpaper.targetDate` | The date counted down to (`YYYY-MM-DD`). |
   | `wallpaper.text` | The text drawn on the picture; `{days}` becomes the number of days left. |
   | `wallpaper.time` | The suggested daily update time (`HH:mm`). It also updates at every logon. |
   | `wallpaper.targets` | The suggested places: the desktop, the lock screen or both. |

5. Wait for the **Auto Update Config and Install** and **Build EXE** actions to finish.
6. Download `release/install.exe` and run it on the computer, from the desktop of the user whose wallpaper should change. It needs no administrator rights and installs only for that user. To install for someone else, send them just this file.

The installer is a short wizard: it shows the date and a preview of the text, lets the user change the daily time and choose the desktop, the lock screen or both (starting from `wallpaper.time` and `wallpaper.targets`), then shows each install step with a progress bar and finally the new wallpaper. The choices are kept in `%APPDATA%\.wallpaper_countdown\settings.json`, so later changes to `config.json` do not override them. `install.exe -Silent` installs without a window, with the values in `config.json`.

Only one version is installed at a time: the countdown or the [rotation](https://github.com/TsofnatMaman/AutoCustomBackgroundDesktop/tree/inspirational-quotes-spotlight), of one branch. If one is already installed, the wizard asks whether to replace it, and uninstalls it once the new files are downloaded. `-Silent` replaces it without asking.

Later changes to the picture, date or text in the repository are picked up on the next run, without reinstalling.

## Keeping the pictures private (optional)

The repository can stay public while the pictures are readable only with an access key.

1. Open <https://tsofnatmaman.github.io/AutoCustomBackgroundDesktop/#encrypt>, click **Generate** and save the key. Never commit it.
2. Drop your pictures on the page and download the `.enc` files. Nothing leaves your computer.
3. Upload the `.enc` files to `backgrounds/` instead of the pictures. Set `github.imagePath` to the encrypted file, `.enc` included (`backgrounds/1.jpg.enc`): a path ending in `.enc` is opened with the key, any other path is a plain picture.
4. Send the key privately to whoever installs.

During installation, and whenever the key stops working (new key, or pictures encrypted only later), a small window asks for the key, at most once every 20 hours. A key is kept only if it opens the picture, encrypted with Windows DPAPI for that Windows user.

Only the pictures are encrypted: `config.json` and file names stay public, and pictures pushed earlier without encryption stay in the repository history. The format (`WPE1`: AES-256-CBC with HMAC-SHA256, key from PBKDF2-SHA256 with 200,000 rounds) is described in `Src/Modules/Crypto.psm1`.

## Uninstalling

Open Windows **Settings > Apps > Installed apps**, find **רקע מתחלף לאחור** and click **Uninstall**, as for any other app, or run `release/uninstall.exe` as the same Windows user. After one confirmation it shows its steps as it clears the desktop wallpaper if it is the app's picture, restores the lock screen if the app changed it, removes the scheduled task and deletes `%APPDATA%\.wallpaper_countdown` and the entry in Settings. If the task cannot be removed, the folder and the entry are kept so that you can run it again. `uninstall.exe -Silent` does the same without a window, and so does the app itself, automatically, on the target date.

## How it works

| File | Role |
|---|---|
| `Src/install.ps1` | Built into `install.exe`. Downloads only the files it needs (its `Src` folder and the image, not the rest of the repository) and keeps them in `%APPDATA%\.wallpaper_countdown`, lists the app in Settings, registers the scheduled task and runs it once. |
| `Src/run_hidden.vbs` | Runs `daily_run.ps1` for the scheduled task, and `uninstall.ps1` for Settings, without a console window. |
| `Src/daily_run.ps1` | The daily update: refresh `config.json` and the picture, draw the countdown, set the wallpaper; uninstall on the target date. |
| `Src/uninstall.ps1` | Removes the app. Built into `uninstall.exe`, and also installed, for Settings and for the target date. |
| `Src/SetupWindow.ps1` | The window of the installer and the uninstaller, the step runner they share and the page that asks for the key. |
| `Src/Modules/Config.psm1` | Validates downloaded config files and counts the days. |
| `Src/Modules/Remote.psm1` | Downloads files from the repository. |
| `Src/Modules/Crypto.psm1` | Decrypts `.enc` pictures and stores the key. |
| `Src/Modules/KeyPrompt.psm1` | The window that asks for the key. |
| `Src/Modules/Image.psm1` | Draws the countdown on the picture. |
| `Src/Modules/Wallpaper.psm1` | Sets the desktop wallpaper and the lock screen. |

Downloaded files are not trusted blindly: a new `config.json` must keep the installed repository and task name, `imagePath` must stay inside the repository, and sizes are limited. Only the picture itself is downloaded, on every run, and the only pictures kept on the computer are in `%TEMP%\wallpaper_countdown_images` (the rest of the repository is not copied). If a download fails, the last good picture is used.

The daily run logs to `%APPDATA%\.wallpaper_countdown\logs` (its last 30 runs); the installer and uninstaller log to `%TEMP%\wallpaper_countdown_install.log` and `wallpaper_countdown_uninstall.log`. Nothing stays behind after uninstalling except these two log files in `%TEMP%`, which Windows cleans up.

## Development

Run the tests on Windows with [Pester](https://pester.dev/) 5:

```powershell
Invoke-Pester .\Tests
```

```bash
python3 -m unittest discover -s Tests -p 'test_*.py'
```

The website, with [Playwright](https://playwright.dev/):

```bash
node --test Tests/page.test.js
```

GitHub Actions:

- `auto-update-config.yml` points `Src/config.json` and `Src/install.ps1` at the fork and at the branch that was pushed, so each event's branch installs from itself, without being merged into `main`. An installed copy keeps following its branch: it ignores a `config.json` that names another one.
- `build-exe.yml` builds the EXE files with `scripts/build_exe.ps1` ([ps2exe](https://github.com/MScholtes/PS2EXE)) and commits them to `release/`.
- `windows-wallpaper-tests.yml` runs the tests, then builds the EXE files and runs `Tests/EndToEnd.ps1`, which clicks through their windows on the runner and uploads screenshots of them.

### Your fork's Actions tab shows no runs at all

That means step 2 above (enabling workflows on your fork) hasn't been done yet — do that first. Once enabled, note that `build-exe.yml` only rebuilds the EXE files on a push that touches `Src/install.ps1`, `Src/uninstall.ps1`, `Src/SetupWindow.ps1`, `Src/icons/**`, or `scripts/build_exe.ps1` (see its `paths:` filter), or after `auto-update-config.yml` finishes successfully — editing `Src/config.json` or adding a picture alone won't rebuild them, and that's expected.
