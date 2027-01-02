# Rotating Wallpaper for Windows

Every day, the Windows desktop (and, if you want, the lock screen) shows the next picture from your fork of this repository, in the order of their names, and starts again from the first one after the last. Add or delete files on GitHub and every installed computer follows on its next run.

> This is the **inspirational-quotes-spotlight** branch (pictures are shown in the order of their names). Fork from here for a wallpaper that changes picture each day. For one picture with a countdown to a date, use `main`.

## Setting up

1. Fork this repository and create a branch for the event (or use this one).
2. Put the pictures in a folder of the repository (`backgrounds/default` by default). You can keep several folders, e.g. one per event, and choose in step 3 when each is used.
   - Any names, as `jpg`, `jpeg`, `png` or `bmp` files: letters (Hebrew too), digits, spaces, `-`, `_` and `.`. Other files are ignored.
   - The order is the order of the names, with numbers compared as numbers: `1.jpg`, `2.png`, `10.jpg`, then `a.jpg`, `B.png`. To choose the order, start the names with numbers: `01-beach.jpg`, `02-city.jpg`.
3. Optionally edit `Src/config.json`:

   ```json
   {
     "system": { "taskName": "ChangeWallpaperEveryDay" },
     "github": {
       "username": "YourGitHubUser",
       "repository": "AutoCustomBackgroundDesktop",
       "branch": "main"
     },
     "registration": {
       "owner": "YourGitHubUser",
       "formUrl": "https://docs.google.com/forms/d/e/FORM_ID/formResponse",
       "fields": { "email": "entry.1", "branch": "entry.2", "user": "entry.3", "action": "entry.4" }
     },
     "schedule": {
       "rules": [
         {
           "name": "General", "enabled": true, "calendar": "hebrew", "when": "* * * *",
           "dir": "backgrounds/default", "includeSubfolders": false, "rotation": "global"
         }
       ]
     },
     "wallpaper": {
       "time": "00:30",
       "targets": { "desktop": true, "lockScreen": false }
     }
   }
   ```

   | Key | Meaning |
   |---|---|
   | `system.taskName` | Name of the Windows scheduled task (the user's SID is appended). |
   | `github.*` | Where the app downloads updates from. Filled in automatically on push. |
   | `registration` | Optional: a Google form that collects the e-mail addresses of the people who install. See [Collecting e-mail addresses](#collecting-e-mail-addresses-optional). |
   | `schedule.rules` | The folders the pictures are taken from, and when. For one folder all year, keep just the `General` rule, whose `* * * *` is every day, and set its `dir`. See [Which folder is used](#which-folder-is-used). |
   | `wallpaper.time` | The suggested daily update time (`HH:mm`). It also updates at every logon. |
   | `wallpaper.targets` | The suggested places: the desktop, the lock screen or both. |

4. Wait for the **Auto Update Config and Install** and **Build EXE** actions to finish, and then about 5 more minutes: GitHub can keep serving the previous version of a file for that long after it changes.
5. Download `release/install.exe` and run it on the computer, from the desktop of the user whose wallpaper should change. It needs no administrator rights and installs only for that user. To install for someone else, send them just this file.

The installer is a short wizard: it lets the user change the daily time and choose the desktop, the lock screen or both (starting from `wallpaper.time` and `wallpaper.targets`), then shows each install step with a progress bar and finally the new wallpaper. The choices are kept in `%APPDATA%\.wallpaper_rotation\settings.json`, so later changes to `config.json` do not override them. `install.exe -Silent` installs without a window, with the values in `config.json`.

Later changes to the pictures or to `schedule` in the repository are picked up on the next run, without reinstalling. Wait about 5 minutes after a change before checking it on a computer: a run before that may still get the previous version from GitHub, and then the change appears on the run after it.

Installing again over an existing installation keeps its time, places and access key; the wizard shows them, and they can be changed there. Only the e-mail address, which is not kept on the computer, is asked for again.

## Which picture is shown

The pictures are sorted by name in natural order (`2` before `10`, case ignored), and the picture of a day is the one at position *days since 2000-01-01 modulo the number of pictures*. So:

- every computer shows the same picture on the same day, and it stays the same all day;
- after the last picture it goes back to the first;
- adding or deleting a picture needs nothing else: the app lists the folder on GitHub on every run, so the rotation continues over the files that exist (the day's picture can shift, since the count changed);
- only the picture of the day is downloaded, and it is the only one kept on the computer, in `%TEMP%\wallpaper_rotation_images` (the rest of the repository is not copied). If GitHub cannot be reached, or a download fails, the last picture stays.

## Which folder is used

Each rule of `schedule` in `Src/config.json` gives a picture folder for some dates. The `General` rule is for every day (`* * * *`), and gives way to any other, such as one for Elul or for a holiday. The Hebrew calendar is built into Windows PowerShell, so nothing else is installed. The file already has rules for Elul and the holidays, as in Israel. The general pictures are in `backgrounds/default` and sample folders for some of its rules are next to it in `backgrounds/` (made by `scripts/generate_event_images.py`): several pictures (`elul`, `chanukah`, `purim`, `rosh-hashana`), one (`yom-kipur`, `zom-gedalia`, `tu-bishvat`), none (`aseret-yemei-teshuva`, which holds only a README), and the rest have no folder at all.

```json
"schedule": {
  "rules": [
    {
      "name": "General", "enabled": true, "calendar": "hebrew", "when": "* * * *",
      "dir": "backgrounds/default", "includeSubfolders": false, "rotation": "global"
    },
    {
      "name": "Elul", "enabled": true, "calendar": "hebrew", "when": "* Elul",
      "dir": "backgrounds/elul", "includeSubfolders": false, "rotation": "fromStart"
    }
  ]
}
```

Every rule has all of these fields, with `null` where one is not needed (a missing field makes the rule invalid):

| Field | Meaning |
|---|---|
| `name` | A name for the log. May be `null`. |
| `enabled` | `false` turns this rule off without deleting it. `null` means on. |
| `calendar` | `hebrew` or `gregorian`: the calendar that `when` is read in. |
| `when` | The dates, as an expression. See below. |
| `dir` | The picture folder for these dates, relative to the repository root, e.g. `backgrounds/summer`. |
| `includeSubfolders` | `true` or `false` (never `null`): whether the pictures of the subfolders of `dir` are used too. They are ordered by their path, e.g. `a.jpg`, `summer/1.jpg`. |
| `rotation` | `fromStart`: the rule's first date in the year shows the first picture, and each of its dates the next one. `global` or `null`: by the day since 2000-01-01, as in [Which picture is shown](#which-picture-is-shown). |

`when` is an expression in the manner of cron, in English or Hebrew. It is made of one of three forms:

```
DATE
DATE - DATE
DATE +N
```

1. **`DATE`:** all the days that match the date.
2. **`DATE - DATE`:** a period, from the start date to the next end date, both included.
3. **`DATE +N`:** `N` days in a row, starting on the date (up to 385).

Any number of them can be joined with `@`, and then a date has to match **all** of them, in any order:

```
... @ ... @ ...
```

`DATE` is always written in the same order, with spaces between its parts:

```
DD MM YYYY WD
```

| Part | What it is | Values |
|---|---|---|
| `DD` | Day of the month | `1` to `31`, or Hebrew letters: `א`, `טו`, `ל` |
| `MM` | Month, always a name | `Tishrei` / `תשרי`, `Dec`. A name of two words has `_` for the space: `Adar_I`. `Adar` is Adar II in a leap year |
| `YYYY` | Year | `5787`, `תשפ״ז`, `2027` |
| `WD` | Weekday | `Sunday` to `Shabbat`, `ראשון` to `שבת`, `א` to `ש` |

Each part can be:

| Written | Meaning | Example for `DD` |
|---|---|---|
| `*` | All | `*` |
| `X` | One value | `15` |
| `X-Y` | A range | `1-10` |
| `X,Y-Z,...` | A list of values and ranges | `1-3,10-12,30` |

Parts that are not needed can be left out from the end, which is the same as `*`: `10 Tishrei` is `10 Tishrei * *`, in every year and on any weekday.

| `when` | Dates |
|---|---|
| `10 Tishrei` | Yom Kippur, every year |
| `10 Tishrei 5787` | Yom Kippur of 5787 only |
| `* Elul` | The whole month of Elul |
| `1,30` | Every Rosh Chodesh (the 1st, and the 30th when there is one) |
| `* * * Shabbat` or `* * * שבת` | Every Shabbat |
| `* Elul * Shabbat` | Every Shabbat of Elul |
| `13 * * Friday` | Friday the 13th (with `"calendar": "gregorian"`) |
| `1-3,10-12 Nisan-Sivan,Elul 5787-5789` | The 1st to the 3rd and the 10th to the 12th of each of Nisan, Iyar, Sivan and Elul, in the years 5787 to 5789 |
| `20 Av - 10 Tishrei` | From 20 Av to Yom Kippur, every year |
| `20 Av 5787 - 10 Tishrei 5788` | The same period, once |
| `20 Av - 10 Tishrei 5788` or `20 Av 5787 - 10 Tishrei` | The same as the line above: a year at one end is enough |
| `1 - 10` | The 1st to the 10th of every month |
| `25 Kislev +8` | Chanukah, whether Kislev has 29 or 30 days |
| `25 Kislev 5787 +8` | Chanukah of 5787 only |
| `* * * Friday +2` | Every Friday and Shabbat |
| `* * * Shabbat @ 20 Av - 10 Tishrei` | Every Shabbat of the period |
| `1 @ 1 Elul 5787 - 30 Nisan 5788` | The 1st of every month, from Elul 5787 to Nisan 5788 |
| `* * * Shabbat @ 1,30 @ 1 Cheshvan - 30 Nisan` | A Shabbat that is also Rosh Chodesh, from Cheshvan to Nisan |

A period ends on the first day that matches its end date, so write a day there: `1 Av - 29 Elul`, not `* Av - * Elul`. A period longer than a year needs a year at both ends. If the month does not have the end day that year (such as 30 Cheshvan in a short one), the period ends on the last day of the month.

When rules overlap, the most specific wins: the one with the fewest dates a year (if equal, one with a year, then the first one listed). For example, Shabbat (about 50) gives way to Rosh Chodesh (about 20), both to Chanukah (8), all of them to Yom Kippur (1), and the general rule to every other. Elul (29) also wins over Shabbat, unless you add a rule for `* Elul * Shabbat`. When the winning rule's folder is missing or has no pictures, the next rule that matches today is used, so the general pictures come last. If no rule has a picture, the last picture stays. A rule that is invalid is skipped, and the log says why. The day changes at midnight, not at sunset.

## Keeping the pictures private (optional)

The repository can stay public while the pictures are readable only with an access key.

1. Open <https://tsofnatmaman.github.io/AutoCustomBackgroundDesktop/#encrypt>, click **Generate** and save the key. Never commit it.
2. Drop your pictures on the page and download the `.enc` files. Nothing leaves your computer.
3. Upload the `.enc` files to `backgrounds/default/` instead of the pictures. Keep each file's name and add `.enc` (`1.jpg.enc`, `beach.png.enc`), so the order does not change: a file ending in `.enc` is opened with the key, any other file is a plain picture. Encrypted and plain pictures can be mixed.
4. Send the key privately to whoever installs.

During installation, and whenever the key stops working (new key, or pictures encrypted only later), a small window asks for the key, at most once every 20 hours. A key is kept only if it opens the picture, encrypted with Windows DPAPI for that Windows user.

Only the pictures are encrypted: `config.json` and file names stay public, and pictures pushed earlier without encryption stay in the repository history. The format (`WPE1`: AES-256-CBC with HMAC-SHA256, key from PBKDF2-SHA256 with 200,000 rounds) is described in `Src/Modules/Crypto.psm1`.

## Collecting e-mail addresses (optional)

If `Src/config.json` has `registration`, the installer requires an e-mail address and sends it to a Google form, with the branch name and the Windows user name. Uninstalling sends the branch and the user name again, without the address. Deleting `registration` removes the field.

## Updating the program

The pictures and `config.json` are refreshed on every run. The program itself, the rest of `Src`, changes on an installed computer only when you publish a **signed version** and the user agrees to install it: the daily run shows a window with what is new, and **Later** puts it off for 3 days. The choices, the access key and `config.json` are kept. Adding a picture or editing `config.json` needs no version, no approval and no installation.

Once, on your own computer:

1. Run `.\scripts\new_signing_key.ps1` and choose a passphrase. The private key is kept encrypted in `.wallpaper_signing` in your user folder. Keep a copy of that file and of the passphrase in another safe place, and never commit or send them.
2. Commit and push `Src/update-key.xml`, the public key. What is installed **from then on** accepts your updates; earlier installations have to be installed again once, which keeps their choices.

For each version, on the branch that the app is installed from, after pulling it and testing it:

```powershell
.\scripts\publish_update.ps1 -Notes 'What is new, as the users will read it'
```

Add `-NewSettings` when the version has something new to choose in the installer, or changes the scheduled task. After the update each user then gets one page with the settings, filled in with the earlier choices; nothing is uninstalled, and the e-mail address and the access key are not asked for again. A user who closes the page keeps the earlier choices. Without it, the update asks nothing more. A computer that skipped such a version gets the page with the next one.

It shows what changed since the last signed version and asks you to approve it, raises `Src/version.txt`, signs the files and makes two commits. The version is published when you push them, as they are: a squash or a rebase would drop the commit that the signature names. Changes to `Src` that you did not sign do not reach installed computers.

What the signature protects, and what it does not:

- Who gets into the GitHub account or the repository, but has no private key, cannot make installed computers run code. An update is refused if its signature is wrong, a file differs from the signed one, it was signed for another repository or branch, or it is not newer than the installed version.
- It does not cover the pictures and `config.json`, which are not code, or `install.exe` and a new installation, which trust the repository as it is at that moment.
- If the private key is lost, no more updates can be signed, and the app has to be installed again with a new key. If it leaks, delete it, make a new one and install again.

A fork makes its own key in the same way, and each branch publishes its own versions.

## Uninstalling

Open Windows **Settings > Apps > Installed apps**, find **זרקור של השראה** and click **Uninstall**, as for any other app, or run `release/uninstall.exe` as the same Windows user. After one confirmation it shows its steps as it clears the desktop wallpaper if it is the app's picture, restores the lock screen if the app changed it, removes the scheduled task and deletes `%APPDATA%\.wallpaper_rotation` and the entry in Settings. If the task cannot be removed, the folder and the entry are kept so that you can run it again. `uninstall.exe -Silent` does the same without a window. `uninstall.exe` runs the uninstaller of the installed version, so an EXE that was downloaded long ago removes a newer version completely; its own code is used only when that one is missing or damaged.

## How it works

| File | Role |
|---|---|
| `Src/install.ps1` | Built into `install.exe`. Downloads only the files it needs (its `Src` folder, not the pictures) and keeps them in `%APPDATA%\.wallpaper_rotation`, lists the app in Settings, registers the scheduled task and runs it once. |
| `Src/run_hidden.vbs` | Runs `daily_run.ps1` for the scheduled task, and `uninstall.ps1` for Settings, without a console window. |
| `Src/daily_run.ps1` | The daily update: refresh `config.json`, pick the day's picture, download it and set the wallpaper, and offer a new version of the program. |
| `Src/uninstall.ps1` | Removes the app. Built into `uninstall.exe`, and also installed, for Settings. |
| `Src/SetupWindow.ps1` | The window of the installer and the uninstaller, the step runner they share and the page that asks for the key. |
| `Src/Modules/Config.psm1` | Validates downloaded config files and chooses the day's picture. |
| `Src/Modules/Schedule.psm1` | Chooses the picture folder of a date from the schedule rules. |
| `Src/Modules/When.psm1` | Reads the `when` expressions and finds their dates. |
| `Src/Modules/Calendar.psm1` | The calendars, Hebrew and Gregorian, with the names of their months and weekdays. |
| `Src/Modules/Remote.psm1` | Downloads files and lists the picture folder from the repository, and submits the registration form. |
| `Src/Modules/Crypto.psm1` | Decrypts `.enc` pictures and stores the key. |
| `Src/Modules/KeyPrompt.psm1` | The window that asks for the key. |
| `Src/Modules/Update.psm1` | Checks a signed version of the program, downloads and installs it. |
| `Src/Modules/UpdatePrompt.psm1` | The window that offers a new version. |
| `Src/update-key.xml`, `Src/version.txt` | The public key that updates are checked with (once you make one), and the version of the program. |
| `Src/Modules/Image.psm1` | Checks a picture and saves it as PNG. |
| `Src/Modules/Wallpaper.psm1` | Sets the desktop wallpaper and the lock screen. |

Downloaded files are not trusted blindly: a new `config.json` must keep the installed repository and task name, at least one of its rules must be valid, the folder of a rule must stay inside the repository, and sizes are limited. If a download fails, the last good picture is used.

The daily run logs to `%APPDATA%\.wallpaper_rotation\logs` (its last 30 runs); the installer and uninstaller log to `%TEMP%\wallpaper_rotation_install.log` and `wallpaper_rotation_uninstall.log`. The picture of the day is kept in `%TEMP%\wallpaper_rotation_images`. Nothing stays behind after uninstalling except these two log files in `%TEMP%`, which Windows cleans up.

## Development

The tests run all of the code, and the CI fails when a line or a branch has none. On Windows, with [Pester](https://pester.dev/) 5.7 (the tests that change the wallpaper run only in the CI, so on your own computer it lists their code as not run):

```powershell
.\Tests\RunAll.ps1
```

The Python scripts, with `coverage`, `numpy` and `pillow`:

```bash
python3 -m coverage run --branch --source=scripts -m unittest discover -s Tests -p 'test_*.py' && python3 -m coverage report -m
```

GitHub Actions:

- `auto-update-config.yml` points `Src/config.json` and `Src/install.ps1` at the fork and at the branch that was pushed, so each event's branch installs from itself. An installed copy keeps following its branch: it ignores a `config.json` that names another one.
- `build-exe.yml` builds the EXE files with `scripts/build_exe.ps1` ([ps2exe](https://github.com/MScholtes/PS2EXE)) and commits them to `release/`.
- `windows-wallpaper-tests.yml` runs the tests, builds the EXE files, and runs `Tests/EndToEnd.ps1`, which clicks through their windows on the runner and uploads screenshots of them.
