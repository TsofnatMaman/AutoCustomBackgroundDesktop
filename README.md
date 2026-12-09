# Daily Countdown Wallpaper for Windows

Automatically sets your Windows desktop wallpaper to a base image with a **countdown text** rendered on top, updating daily until a target date. The app runs silently in the background via Windows Task Scheduler.

---

## Features

- Downloads a fresh base image and config daily from your GitHub repository.
- Renders a customizable countdown text (with shadow and semi-transparent background) onto the image.
- Sets the rendered image as the Windows desktop wallpaper, Windows lock screen, or both (desktop by default).
- Runs silently — no visible PowerShell window.
- Task Scheduler integration:
  - Daily at a configured time (default `00:30`).
  - At every user logon.
  - Starts when available (catches up if the PC was off).
  - Runs on battery.
- Modular architecture with full Pester test coverage.
- When the countdown reaches zero or below, the app displays an uninstall reminder.

---

## Requirements

- Windows 10 / 11
- PowerShell 5.1+ (or PowerShell 7 with Windows compatibility)
- .NET Framework (for `System.Drawing`)
- Internet access (for initial install and daily config/image sync from GitHub)

---

## Installation

1. Fork this repository, open new branch for each event and push your customizations (see [Configuration](#configuration) below).
2. Download or use `release/install.exe`.
3. Sign in to the Windows account whose wallpaper should change, then double-click `install.exe` normally and approve the automatic Windows UAC prompt. The installer detects the account owning the current Windows Explorer desktop, installs to that account's profile, and registers a limited interactive task for it. If multiple desktop users are detected in the session, installation stops rather than guessing.

The installer will:
- Download the repository ZIP from GitHub into `%APPDATA%\.wallpaper_countdown`.
- Load `Src/config.json` and register a Windows Scheduled Task (`ChangeWallpaperEveryDay`) that runs `Src/daily_run.ps1` silently via `Src/run_hidden.vbs`.
- Validate that the scheduled task belongs to the same Windows account and is enabled.
- Run `daily_run.ps1` immediately so the wallpaper is updated right away.

---

## Configuration

Edit `Src/config.json` before pushing to GitHub (the installer will pick it up automatically, and the daily run will keep it in sync):

```json
{
  "system": {
    "taskName": "ChangeWallpaperEveryDay",
    "appFolder": ".wallpaper_countdown"
  },
  "github": {
    "username": "YourGitHubUsername",
    "repository": "YourRepoName",
    "branch": "main",
    "imagePath": "backgrounds/1.jpg"
  },
  "wallpaper": {
    "targetDate": "2026-12-31",
    "text": "...עוד {days} ימים",
    "time": "00:30",
    "targets": {
      "desktop": true,
      "lockScreen": false
    }
  }
}
```

| Key | Description |
|---|---|
| `system.taskName` | Name of the Windows Scheduled Task. |
| `system.appFolder` | Folder name under `%APPDATA%` used for local storage. |
| `github.username` | Your GitHub username (owner of the fork). *Automatically updates when pushed* |
| `github.repository` | Repository name. *Automatically updates when pushed* |
| `github.branch` | Branch to pull config and image from. *Automatically updates when pushed*|
| `github.imagePath` | Relative path to the base wallpaper image in the repo. **Changes take effect on the next daily run.** |
| `wallpaper.targetDate` | The target countdown date (`YYYY-MM-DD`). |
| `wallpaper.text` | Text rendered on the wallpaper. Use `{days}` as a placeholder for the day count. |
| `wallpaper.time` | Daily trigger time for the Scheduled Task (`HH:mm`). |
| `wallpaper.targets.desktop` | Enable desktop updates (`true` or `false`). |
| `wallpaper.targets.lockScreen` | Enable lock screen updates (`true` or `false`). |

> **Note:** GitHub Actions workflows automatically run on push:
> - `.github/workflows/auto-update-config.yml` keeps `Src/config.json` and `Src/install.ps1` aligned with the current GitHub context.
> - `.github/workflows/build-exe.yml` builds `install.exe` and `uninstall.exe`, then updates `release/*.exe`.

---

## Keeping images private (optional encryption)

The repository can stay public while the images are unreadable to everyone who does not have the access key. Images are encrypted **in the browser** before they are uploaded, and `install.exe` decrypts them locally.

**For the person who uploads images**

1. Open the shared encryption page: <https://tsofnatmaman.github.io/AutoCustomBackgroundDesktop/encrypt.html>. Forks do not need their own copy. (The page is `docs/encrypt.html`; it also works as a downloaded file opened in any browser, even offline.)
2. Click **Generate** to create a key, then copy and save it. Without the key the images cannot be recovered. Never commit the key.
3. Drop your images on the page and download the `.enc` files. Nothing leaves your computer; the page cannot open network connections.
4. Upload the `.enc` files to `backgrounds/` (for example with **Add file → Upload files** on GitHub). Do **not** upload the original images.
5. Keep `github.imagePath` pointing at the original name, such as `backgrounds/1.jpg`. The app asks for `backgrounds/1.jpg.enc` automatically.
6. Give the key to the people who install, through a private channel.

**For the person who installs**

Run `install.exe`. When the repository contains encrypted images, a small window asks for the key. A wrong key is rejected on the spot. If encrypted images appear later (or the key changes), the daily run notices that the download fails although `<imagePath>.enc` exists and opens the same window, at most once every 20 hours. The key is kept only if it really decrypts the image; choosing "Later" changes nothing. The key is stored encrypted with Windows DPAPI for that Windows user only, and is never written to the repository.

**Good to know**

- Only the images are encrypted. `config.json` (target date, text) and file names stay public.
- Anyone who has the key can decrypt every image encrypted with it. Use a different key per event, and re-encrypt if a key leaks.
- Images that were already pushed unencrypted remain visible in the repository history.
- Format and algorithms: `WPE1` = AES-256-CBC + HMAC-SHA256, key from PBKDF2-SHA256 (200,000 iterations). See `Src/Modules/Crypto.psm1`. Requires .NET Framework 4.7.2 or newer (default on current Windows 10/11).
- Unencrypted images keep working. If a key is stored but only a plain image exists, the app falls back to the plain one.

---

## How It Works

1. **Install** — `install.ps1` downloads the repo ZIP, extracts it to `%APPDATA%\.wallpaper_countdown`, registers the scheduled task, and runs the first daily update.
2. **Daily run** — `Src/daily_run.ps1` orchestrates each update:
   - Polls `Src/config.json` from GitHub to stay in sync with any config changes you push.
   - Downloads the latest base image from `github.imagePath`.
   - Computes the number of days remaining until `wallpaper.targetDate`.
   - If days remaining ≤ 0: prints a completion message prompting you to run `uninstall.exe`.
   - Otherwise: renders the countdown text onto the image using GDI+ (`System.Drawing`) and applies it to the selected destinations: desktop via `SystemParametersInfo`, lock screen via the Windows Runtime `LockScreen.SetImageFileAsync` API.
3. **Silent execution** — `Src/run_hidden.vbs` launches `daily_run.ps1` via `wscript.exe` with window style `0` (hidden), so no console window appears.

### Module overview

| Module | Responsibility |
|---|---|
| `Src/Modules/Logging.psm1` | File-based structured logging (`Initialize-Logging`, `Write-Log`). |
| `Src/Modules/Config.psm1` | Reads and validates `config.json` (`Get-Config`). |
| `Src/Modules/Downloads.psm1` | Polls remote config and images from GitHub with cache-busting headers (`Get-RemoteBaseUrl`, `Poll-RemoteConfig`, `Poll-Img`). |
| `Src/Modules/Crypto.psm1` | Decrypts `.enc` images and stores the access key per Windows user (`Unprotect-WpeFile`, `Save-WpeKey`, `Get-WpeKey`). |
| `Src/Modules/Countdown.psm1` | Calculates days remaining and formats the display text (`Get-DaysRemaining`, `Get-DaysText`). |
| `Src/Modules/Image.psm1` | Renders text overlay onto the base image and saves a JPEG (`Export-CountdownImage`). |
| `Src/Modules/System.psm1` | Sets the desktop wallpaper (`Set-Wallpaper`) and lock screen (`Set-LockScreenWallpaper`) via Windows APIs. |
| `Src/Modules/WallpaperTarget.psm1` | Validates independent wallpaper destinations (`Get-WallpaperTargets`) with a backward-compatible desktop default. |

### Lock screen notes

The project creator selects targets independently using `wallpaper.targets.desktop` and `wallpaper.targets.lockScreen` in `Src/config.json`. Existing configurations default to desktop only, and legacy `applyTo` remains supported. The daily countdown image is reused for each selected destination. The option is available through configuration (there is no graphical settings screen).

Lock screen updates use the Windows Runtime API and must run as a supported 64-bit Windows process under the signed-in user. Windows-managed or organization-enforced lock screens may reject changes; failures are recorded in the application log without preventing the desktop update. The feature does not change system-wide lock screen policies or protected Windows files. Validate on your target Windows 10/11 version before deploying.

---

## Uninstallation

From the same Windows account used for installation, run `uninstall.exe` (or `Src/uninstall.ps1`) **without elevation**. The uninstaller will:
- Clear the desktop wallpaper (set to black / blank).
- Remove the Windows Scheduled Task.
- Delete the `%APPDATA%\.wallpaper_countdown` folder.

> If the countdown has already reached zero, the daily run will print a reminder with the path to `uninstall.exe`.

---

## Development

### Run tests

Install [Pester](https://pester.dev/) v5 and run:

```powershell
Import-Module Pester -RequiredVersion 5.7.1 -Force

Invoke-Pester .\Tests
```

### Run tests with code coverage

```powershell
$config = New-PesterConfiguration

$config.Run.Path = ".\Tests"

$config.CodeCoverage.Enabled = $true
$config.CodeCoverage.Path = ".\Src\Modules\*.psm1"

$config.CodeCoverage.OutputFormat = "JaCoCo"
$config.CodeCoverage.OutputPath = ".\coverage.xml"

Invoke-Pester -Configuration $config
```

### Generate HTML coverage report

```powershell
reportgenerator `
  -reports:coverage.xml `
  -targetdir:coverage-report `
  -sourcedirs:Src\Modules
```

### Build EXE

EXE files are built automatically on `push` events that modify `Src/install.ps1` by `.github/workflows/build-exe.yml`.

The workflow:
- builds `install.exe` and `uninstall.exe` on `windows-latest`.
- commits them into `release/install.exe` and `release/uninstall.exe`.
- uploads them as GitHub Actions artifacts (`exes-<branch>-<sha>`).

If you want to build locally, install the [ps2exe](https://github.com/MScholtes/PS2EXE) module, then:

```powershell
Invoke-ps2exe .\Src\install.ps1 .\install.exe `
   -noConsole `
   -requireAdmin `
   -iconFile .\Src\icons\install.ico `
   -title "Wallpaper Installer" `
   -description "Installs wallpaper automation"

Invoke-ps2exe .\Src\uninstall.ps1 .\uninstall.exe `
  -noConsole `
  -iconFile .\Src\icons\uninstall.ico `
  -title "Wallpaper Uninstaller" `
  -description "Uninstalls wallpaper automation"
```

### Verify the per-user task

Run this from a **non-elevated** PowerShell in the account where you installed the app:

```powershell
$cfg = Get-Content "$env:APPDATA\.wallpaper_countdown\Src\config.json" -Raw | ConvertFrom-Json
$sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$name = "$($cfg.system.taskName)-$sid"
Get-ScheduledTask -TaskName $name -ErrorAction Stop | Format-List TaskName,State,Actions,Triggers,Principal
Get-ScheduledTaskInfo -TaskName $name | Format-List LastRunTime,LastTaskResult,NextRunTime
```

Installer diagnostics: `<target user's profile>\AppData\Local\WallpaperCountdown\logs\install.log`. An administrator's previous installation remains in the admin profile until separately cleaned up. The new installer uses the active desktop account instead of the UAC administrator account. The installer requests elevation automatically through its EXE manifest (UAC); run it from the intended user's desktop. The first update runs through the task in the target user's interactive session.
