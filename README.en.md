# LimpezaPC

[![tests](https://github.com/alefricardo-byte/limpeza-pc/actions/workflows/tests.yml/badge.svg)](https://github.com/alefricardo-byte/limpeza-pc/actions/workflows/tests.yml)
![Windows 10/11](https://img.shields.io/badge/Windows-10%20%7C%2011-0078D6)
![PowerShell 5.1](https://img.shields.io/badge/PowerShell-5.1-5391FE)
[![License MIT](https://img.shields.io/badge/license-MIT-green)](LICENSE)

[Português](README.md) · **English**

Automatic cleanup and a leftover-hunting uninstaller for Windows 10/11, written in plain PowerShell: nothing to install beyond what ships with Windows.

- **Configurable daily cleanup:** temp files and system and browser caches. Optionally also history, cookies, the Recycle Bin and personal folders.
- **Revo-style uninstaller:** removes programs and hunts leftovers at 3 depth levels (Safe, Moderate, Advanced). Includes a startup manager, hunter mode and registry restore.

> [!WARNING]
> This tool **deletes files**. That is why it ships with minimal settings and **only simulates** until you arm it with a confirmation phrase. Read [Safety](#safety) before turning on the aggressive options.

> **Disclaimer:** these scripts can delete personal files and change the Windows Registry. Use them at your own risk, review the settings before arming deletion and keep backups. The software is provided "as is", without warranty (see the [license](LICENSE)).

> The user interface and messages are currently in Brazilian Portuguese. Translations are welcome.

---

## Requirements

- Windows 10 or 11
- Windows PowerShell 5.1 (built into Windows)
- Admin rights only for the **uninstaller**. The cleanup runs as your user.

## Installation (one click)

1. Download the repository (**Code → Download ZIP**) and extract it anywhere, or clone it:
   ```powershell
   git clone https://github.com/alefricardo-byte/limpeza-pc.git
   ```
2. Double-click **`Instalar.bat`**.
3. Answer the questions. Pressing Enter on every one keeps the safest settings.

The installer:
- copies the program to `%LOCALAPPDATA%\LimpezaPC\app` (no admin rights needed);
- creates your settings at `%LOCALAPPDATA%\LimpezaPC\user-config.json`;
- schedules the cleanup in Task Scheduler (task **`LimpezaPC`**, daily at 12:00 and at logon);
- creates shortcuts under **Start Menu → LimpezaPC**;
- runs a **simulation** and offers to arm real deletion.

To remove it: **Start Menu → LimpezaPC → Remover LimpezaPC** (or `Remover.bat`). The quarantine and backups are deleted only if you confirm.

| Shortcut | What it does |
|---|---|
| Desinstalador | Opens the uninstaller GUI (asks for admin rights) |
| Simular limpeza | Shows what would be deleted, without deleting anything |
| Ativar exclusão | Simulates, shows the result and asks for the phrase `CONFIRMAR EXCLUSAO` |
| Configurações | Opens `user-config.json` in Notepad |
| Remover LimpezaPC | Uninstalls LimpezaPC |

---

## Safety

| Safeguard | How it works |
|---|---|
| **Simulate until armed** | While `"SafetyArmed": false` (the default), not even the scheduled task deletes anything: it only writes the report `ultima-simulacao.txt`. To arm it, you must type `CONFIRMAR EXCLUSAO`. |
| **Opt-in** | By default only temp files, system caches and browser caches are cleaned. Personal folders, history, cookies and the Recycle Bin are off. |
| **Quarantine** | Files from personal folders are moved into a `.zip` under `%LOCALAPPDATA%\LimpezaPC\quarentena`, kept for 7 days (`QuarantineDays`). Restore them from the **Restaurar** tab or with `limpeza-diaria.ps1 -Restaurar ultimo`. |
| **Protected paths** | OneDrive is protected by default. A personal folder redirected to OneDrive is skipped unless you change `Protected`. |
| **System links** | The cleanup never follows junctions or symlinks, and it keeps `desktop.ini`. |
| **Open browser** | A browser with an open window is skipped that day. The cleanup never closes a window you are using. |

### Risks you should know

- **`Permanent` mode:** with no quarantine and no Recycle Bin, deleted files cannot be recovered.
- **Registry leftovers:** deleting the wrong keys can break other programs. The uninstaller deletes a key only after it has exported and **validated** a `.reg` backup, and you can restore it from the **Restaurar** tab. Still, review **Advanced** items, which are unchecked on purpose.
- **Restore points:** Windows creates at most one every 24 hours, and only when System Protection is on. In batch uninstalls, only the first one gets a restore point.
- **Evidence remover and SSDs:** the button runs `cipher /w`, which overwrites all free space. **This is not recommended on SSDs:** it wears flash cells (write amplification, which shortens drive life) and does little, because TRIM already discards deleted blocks. The tool detects SSDs and warns before running.

---

## Configuration

The defaults live in [`config/default-config.json`](config/default-config.json). **Don't edit that file.** Put only what you want to change in `%LOCALAPPDATA%\LimpezaPC\user-config.json`. Keys you set override the defaults, and lists are replaced as a whole.

| Key | Default | Description |
|---|---|---|
| `SafetyArmed` | `false` | `true` allows real deletion. Use the *Ativar exclusão* shortcut instead of editing it by hand. |
| `Schedule.Enabled` / `DailyAt` / `AtLogon` | `true` / `"12:00"` / `true` | Schedule. Run `Instalar.bat` again after changing it. |
| `Clean.UserTemp`, `TempMinAgeDays`, `TempExclusions` | `true`, `1`, `["claude"]` | User temp files older than N days, except the listed subfolders |
| `Clean.CrashDumps`, `ErrorReports`, `InternetCache`, `ShaderCache`, `Thumbnails` | `true` | System junk (user level) |
| `Clean.BrowserCache` | `true` | Chrome, Edge and Brave cache (all profiles) |
| `Clean.BrowserHistory` | `false` | History, sessions and open tabs |
| `Clean.BrowserCookies` | `false` | Cookies and site data (you get signed out; saved passwords stay) |
| `Clean.Browsers` | `["Chrome","Edge","Brave"]` | Which browsers to clean |
| `Clean.WipePersonalFolders` | `false` | Delete the contents of personal folders |
| `Clean.PersonalFolders` | `Desktop, Downloads, Documents, Music, Videos, Pictures` | Known folder names or full paths (e.g. `"D:\\Scratch"`) |
| `Clean.PersonalMinAgeDays` | `0` | Only delete personal files not modified in the last N days |
| `Clean.EmptyRecycleBin` | `false` | Empty the Recycle Bin at the end |
| `PersonalDeleteMode` | `"Quarantine"` | `Quarantine`, `RecycleBin` or `Permanent` |
| `QuarantineDays` | `7` | Days each quarantine package is kept |
| `Protected` | `["%OneDrive%", ...]` | Paths that are never touched (environment variables allowed) |

### Command line

```powershell
$lpc = "$env:LOCALAPPDATA\LimpezaPC\app\src\limpeza-diaria.ps1"
powershell -ExecutionPolicy Bypass -File $lpc -Simular            # what would be deleted
powershell -ExecutionPolicy Bypass -File $lpc -Armar              # arm deletion (asks for the phrase)
powershell -ExecutionPolicy Bypass -File $lpc -Desarmar           # back to simulate-only
powershell -ExecutionPolicy Bypass -File $lpc -ListarQuarentena
powershell -ExecutionPolicy Bypass -File $lpc -Restaurar ultimo   # or a package id
```

---

## Uninstaller

Open it from the **Desinstalador** shortcut.

![Installed programs list](assets/programas.png)

<details>
<summary><b>More screenshots</b>: leftovers, startup, restore and tools</summary>

**Leftovers found after uninstalling** (pre-checked items definitely belong to the program; similar-name items are unchecked)

![VLC leftovers in Moderate mode](assets/sobras.png)

**Startup** (disabling deletes nothing)

![Startup manager](assets/inicializacao.png)

**Restore** (registry backups and quarantine)

![Restore tab](assets/restaurar.png)

**Tools**

![Tools tab](assets/ferramentas.png)

</details>

> The screenshots use demo data (`desinstalador.ps1 -Captura assets`): common programs and a fictitious user.

- **Programas:** lists installed programs (classic and Store). The **Desinstalar** button creates a restore point, runs the program's own uninstaller and then scans for leftovers.

  | Scan | Looks for | Pre-checked? |
  |---|---|---|
  | Safe | Install folder, uninstall entry, Start Menu, Store app data | Yes |
  | Moderate | Also folders and keys with the program's exact name (or `Publisher\Program`), shortcuts, startup entries, services and tasks pointing into the install folder | Yes |
  | Advanced | Also similar names, and the publisher folder when it holds only leftovers | **No** |

  The uninstaller never offers: the Windows folder, root folders, OneDrive, **another** program's install folder (or a folder containing it), or anything on the [blocklist](config/blocklist.json).
- **Modo caçador (hunter mode):** pick an open window and choose what to do: uninstall, kill, remove from startup or open its folder.
- **Inicialização (startup):** enable and disable programs that start with Windows, the same way Task Manager does (nothing is deleted).
- **Ferramentas (tools):** simulate or run the cleanup, edit settings, view logs, evidence remover.
- **Restaurar (restore):** restores registry keys from `.reg` backups and restores quarantine packages.

## Development

```powershell
Invoke-Pester .\tests
```

The tests run on Pester 3.4 (built into Windows) and Pester 5 (used in CI). They never delete anything outside Pester's temp folder; the `LIMPEZAPC_DATA` variable redirects the data there.

> `.ps1` files must stay **UTF-8 with BOM**, because Windows PowerShell 5.1 reads files without a BOM as ANSI and garbles accented characters. The installer fixes this automatically.

### Contributing

- **False positive in the uninstaller?** Add the folder or key name to [`config/blocklist.json`](config/blocklist.json) and open a pull request.
- Every change to the cleanup needs a test in `tests/` proving that **nothing is deleted without `SafetyArmed`**.

## License

[MIT](LICENSE). No warranty: you are responsible for what you configure it to delete.
