# Lio Tweaks optimizer tests

## 1. Simulated test (any computer with PowerShell 7)
    pwsh -File packs-src/tests/test-engine.ps1
Fake Windows (registry, powercfg, displays, adapters, Fortnite). 75 checks.
    pwsh -File packs-src/tests/test-center.ps1
Optimization Center (PC Health, network info and test, presets, explanations, read-only proof). 122 checks.
    pwsh -File packs-src/tests/test-backup.ps1               # add -RegressionOnly for parts A and C-K only
Backup safety: an unreadable, damaged, locked or wrong-checksum backup - or a missing backup with a .bak,
.tmp or support copy still next to it - stops every change and is never deleted, overwritten, moved or
cleaned up; saves are atomic and keep the previous version (.bak). There is no recovery option: restoring
a backup is a support task. Before .bak is replaced it is checked: a damaged .bak is kept as an exact support
copy first (and logged), and if no copy can be kept the save is refused. Part A fails on the 4ede609 engine,
part C on commit 91e3e3d, part D on commit 25555bb. Part E (a refused save never leaves an unrecorded power
plan) and part F (Undo reports a restored setting as Restored even when its backup record cannot be updated)
fail on commit 5012eaa. Part G (a real process killed while the power plan is created: it is always recorded or
absent) and part H (registry folders recorded before they are created) fail on commit 28969ba. H8/H8b (a folder
another program creates in the meantime keeps its values) and part I (power-plan cleanup only removes the exact
new plan) fail on commit 53ba081. Part J (Undo never leaves power mode changed after a stale plan record)
fails on commit 2eb34ae. Part K (the refresh rate is never changed; old refresh entries are guidance-only until
the user confirms) fails on commit 9c4edb3.
    pwsh -File packs-src/tests/test-safety.ps1               # add -Engine <file> to run it against another engine
2026-12-06 safety remediation (needs no Windows; uses real child processes and real named locks). L: one copy per
Windows account (a second copy is refused; a race of 8 processes loses nothing; a crashed copy frees the lock; a
backup changed on disk is never overwritten; nothing is saved, applied or undone without the lock; the lock is only
released on the thread that took it). S: settings shared by every account (power plan, USB power, GPU scheduling,
adapter power, Windows Update uploading, network throttling, DNS) keep their TRUE original, with owners, deleted
accounts, "restore for every account", migration of older per-account records and a damaged shared backup. M: the
backup folder is protected AND verified (icacls failures, every write/delete/permission/owner right, owners, links,
files planted by a standard account before protection, re-check before every save). N: the restore-point frequency
setting is never written. Run against d8cd118 it fails for each of these bugs (see the review package).
    pwsh -File packs-src/tests/test-v1-restore.ps1           # add -Script <file> to test another copy
The version 1 Undo script: every genuine old backup (fixtures/v1/genuine, made by the original v1 code; plus any
real-Windows captures in fixtures/v1/windows) restores completely; tampered, malformed, oversized, linked, planted
or foreign backups change nothing and are kept; partial failures keep the backup; the allowlist equals the original
apply code. Real-Windows fixtures: run fixtures/v1/capture-on-windows.ps1 in Windows Sandbox.
    pwsh -File packs-src/tests/test-account-status.ps1
The real account-status and Owners-list functions with Get-LocalUser replaced by a stand-in that throws exactly what
Windows PowerShell 5.1 throws: machine SID from the built-in Administrator (RID 500) with a consistency check, 'Deleted'
only for UserNotFoundException + error ID UserNotFound,...GetLocalUserCommand, everything ambiguous 'Unknown'.
    pwsh -NoProfile -File packs-src/tests/run-harness-safety.ps1      # -CheckOnly: check without running
    pwsh -NoProfile -File packs-src/tests/test-run-harness-safety.ps1 # tests of the launcher itself
Run test-harness-safety.ps1 ONLY through run-harness-safety.ps1, as root in a throwaway Linux container or VM (it needs
CAP_CHOWN and CAP_FOWNER and stops with exit 2 otherwise). The launcher first checks the harness and the three files it
loads (VoidCompat.Helpers.ps1, ../app/LioEngine.ps1, lib/IsolationGuard.ps1) STATICALLY: every finding of its rules must
be one of its 27 reviewed exceptions, pinned by file, rule, enclosing function and the SHA-256 of the whole statement,
each matched exactly as often as reviewed; Invoke-Tool and the L6 racer are pinned as a whole. Anything else is refused
(exit 3) and nothing runs. The harness then runs in the same process from the very object that was checked, and its exit
code is passed through (0 passed, 1 failed, 2 stopped). Limits: the checks are static; the dot-sourced files are read
again by path when the harness loads them (their hashes are compared once more just before, but a change after that is
not detected); child processes and code compiled at run time are not checked by the launcher.
Tests the test tools: test-v1-restore.ps1 and make-genuine-fixtures.ps1 refuse to run on Windows before touching any
file. capture-on-windows.ps1 and test-windows.ps1 start with Invoke-VoidIsolationGate: they refuse unless this is Windows
Sandbox (process token <this computer>\WDAGUtilityAccount with <this machine SID>-504, then type SANDBOX) or a machine
started with -ThrowawayMachine (then type THIS-PC-IS-DISPOSABLE); both phrases are case-sensitive. Their real first
statements are run with Windows simulated (H5). capture-on-windows.ps1 also refuses if %LOCALAPPDATA%\LioTweaks already
holds anything: existing v1 backups are never erased. The compatibility script creates its temporary account (B6-B9) only
after the same confirmation, with a description within New-LocalUser's 48-character limit; it only works in a NEW
void-compat-<GUID> folder directly inside a safe system temp folder (not a drive root, profile, ProgramData, Windows or
Program Files, or inside one; no network, extended-length or unexpanded short path), created with permissions for
Administrators and SYSTEM only plus an inherited OWNER RIGHTS entry that leaves owners only read access (mode 700
elsewhere), checked before any test and again before deleting. Right after it is created it is opened ONCE (never
following a link; on Windows without FILE_SHARE_DELETE, so it cannot be moved while checked) and its real location,
type, owner, access list (inheritance off, only Administrators/SYSTEM plus the read-only OWNER RIGHTS entry; Linux:
mode 700, this account) and emptiness are checked, and its identity (volume + file ID, or device + inode) read, all
through that one handle. If creation, any check or the identity read fails, NOTHING is deleted: whatever is at the path
is left and its location reported. Cleanup deletes nothing unless the folder still has the recorded identity and, again
through its handle, passes the same location, owner and permission rules. Before creating anything the script saves
its process's default owner and makes Administrators the default owner of everything the process creates (read back);
the saved owner (and $env:ProgramData) is restored in a finally block at the end - also written into the report. A
failed restore gets one more attempt (two in total); it counts as restored only when a separate read returns the
original value, and anything else - including an interrupted restore - is reported as FAIL. Only the process's own
token changes. Cleanup is
done by a native helper (C# 5, compiled by Add-Type): on Windows every item inside the tree is opened relative to its
parent's open handle (NtCreateFile with RootDirectory) by the name the parent's listing returned, as itself, without
FILE_SHARE_DELETE, and must have the file ID that listing gave; its owner and whole access list (DACL) are read through
the handle and must leave everyone but Administrators and SYSTEM with read access only (this covers the engine's own
LioTweaks tree, whose permissions the engine replaces); a folder is listed and a file deleted through that same handle.
On Linux cleanup NEVER deletes: the helper inspects the tree read-only (openat with O_NOATIME, statx, getdents64; inode
numbers and mode bits; no unlink) and always reports that deletion is intentionally disabled, so the folder is left and
listed. A link given as the folder is refused without being followed, so its access time is not changed. Anything that
cannot be verified is left untouched (a folder with its contents) and reported; if the helper cannot be loaded, nothing
is deleted. On PowerShell 7.3.12 the compiler rejects the helper as C# 5 (CS8026), so that one H3 check fails there
(7.4.6 accepts it); real Windows PowerShell 5.1 is NOT TESTED. Link detection fails closed. The account is removed only if this run
created it, only by SID, and counts as removed only when Windows answers exactly UserNotFound for that SID. The fake
Get-LocalUser is a compiled cmdlet, so its errors behave as in 5.1 (H7). The GitHub Actions workflow passes the
disposable-machine confirmation only after checking RUNNER_ENVIRONMENT=github-hosted, and every step that runs after a
failure (if: always()) also requires that check to have passed; H6 evaluates every step's condition to prove nothing runs
on a self-hosted runner. capture-on-windows.ps1 refuses unless LOCALAPPDATA is a valid, existing folder whose LioTweaks
folder is missing or empty; the check starts as a refusal, so any error refuses (H5 runs the whole script to prove a
refusal creates nothing).
Shared guards: lib/IsolationGuard.ps1. test-windows.ps1 changes real Windows settings: never on an everyday PC, never
started automatically (only the throwaway GitHub-hosted Actions runners pass its confirmation).
    windows-compat/Test-VoidWindowsCompat.ps1   (real Windows 10/11, Windows PowerShell 5.1, Windows Sandbox)
Asks real Windows the same questions: machine SID against two other sources, the exact Get-LocalUser errors, a real
temporary DISABLED local user created and removed by SID, Owners lists read/written by 5.1 (including the Add-Member
update), real Save-LioBackup round trips and failed saves in its temporary folder, and v1 Validate on every genuine
fixture. NOT run yet. Functions are in windows-compat/VoidCompat.Helpers.ps1.
    windows-compat/Test-VoidMultiBuffer.ps1     (real Windows 10/11, Windows PowerShell 5.1, Windows Sandbox)
The guard's multi-buffer folder listing on real Windows: 2,000 files with 100-character names in a new protected
void-compat-<GUID> folder, listed through the guard's ReadDirBatches with exactly WinList's fetch (several 64 KB
buffers), compared name by name with a separate route (attributes and file IDs); failures after at least one good
buffer (a Windows error, an exception, a malformed buffer, the buffer limit) are refused with every list empty and the
files left in place; the cleanup, which lists through WinList, removes the whole folder. Same gate as the compatibility
run (Windows Sandbox, or -ThrowawayMachine). No account or setting is changed. NOT run yet. Functions are in
windows-compat/VoidMultiBuffer.Helpers.ps1.
    pwsh -NoProfile -File packs-src/tests/test-multibuffer-logic.ps1
The multi-buffer test's own logic on any system: its C# compiles as C# 5, its fetch is WinList's, every failure path
leaves the lists empty (synthetic buffers), and the Windows script starts with the version, administrator and isolation
checks and writes only its folder's files and its two reports. It does not show that real Windows behaves the same.
test-v1-restore.ps1 is Linux/macOS only and refuses to start on Windows.
    pwsh -File packs-src/tests/tools/test-snapshot.ps1
The checklist's read-only snapshot command (tools/Save-VoidSnapshot.ps1) against stand-in Windows readers.
See also `optimize/README.md` for the website tests.
    python3 hub/tests/e2e/e2e_rebuild_refresh_rate.py        # needs Playwright and Chrome
Lio Hub's current shell (`rebuild.js`) in Chrome with a fake Windows backend: opens all 14 pages, clicks every
action and checks that no Hub flow can call a display, refresh-rate or engine command, and that refresh rate is
guidance text only. 10 checks. It passes on 9c4edb3 too (Step 2 did not change the shell); it was proven by
adding a refresh-rate button or a display command to a copy, which fails it. `e2e_hub.py`, `e2e_macro_studio.py`
and `e2e_lio_tweaks.py` target the old Hub layout and time out on the current shell; they are kept, not run.

## 2. Real Windows test (GitHub Actions, Windows Server 2022 + 2025, PowerShell 5.1)
The workflow is read-only (`contents: read`): it never commits or pushes. Results are downloadable artifacts only.
On `lio-hub-rebuild` it also runs the three simulated tests under Windows PowerShell 5.1 and runs
`test-windows.ps1` against this branch's source (`packs-src/app`), separately from the shipped installer build.
None of this replaces a test on a consumer Windows 10/11 PC.
Push to the `windows-test` branch (its netlify.toml has `ignore = "exit 0"`, so Netlify never
builds it). The workflow builds the real zips, extracts the Ultimate Bundle, runs
`test-windows.ps1`, then opens the app through `Lio Tweaks Optimizer.bat -SelfTest`, which
clicks Optimize, PC Check, Optimize again and Undo All. Results are committed to `results/`.

Last run (2026-11-16, FPS diagnosis build, code at 63cfc18) on Windows Server 2022 and 2025 test machines - see `results/`:
- Optimizer engine test: Server 2022 89/89 passed, Server 2025 93/93 passed (incl. PC Check changes nothing, frame cap never lowered, support report has no names).
- All four packs through the real launcher: exit code 0.
- Lio Control Center self-test (normal + tray mode): 111/111 passed on each machine. The earlier tray-mode
  Notepad failure is fixed (tray mode opens apps directly as the signed-in user).
- Limit: apps opened from the admin optimizer window came out with High rights on these machines because their
  Windows shell itself runs with admin rights. On a normal PC this must be checked (checklist C6, C16).
- Fingerprints: every file in every pack matches SAFETY AND TRANSPARENCY.txt; Control Center only in Ultimate.
- PSScriptAnalyzer 1.25.0: 0 findings. Microsoft Defender: 0 detections, all four zips clean.

NOT yet done: any test on a real gaming PC. See the "Real Gaming PC Test Checklist" document.

What it covers: every tweak applied and confirmed with separate Windows APIs; second run
applies nothing twice; Undo All in a new process restores every setting exactly; a second
Windows account (standard user, admin approved) gets the changes while the admin's own
settings stay untouched; standard user without admin gets a clear refusal (exit 2); Fortnite
installed (UTF-16 settings file) and not installed; blocked settings reported as Failed; cleanup removes only
Lio Tweaks' own files (decoy user files, a Temp file and a disguised link survive); standard users cannot write the
backup folder; tampered backups are refused by Undo; every Fortnite process name pauses all 10 shortcuts and they return.

What it CANNOT cover (needs real PCs): real GPUs/monitors above 60Hz, laptops on battery,
Windows 10/11 Home/Pro client editions (restore points), Wi-Fi adapters, a real Fortnite
install, and whether games actually run better.
