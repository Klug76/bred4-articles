---
name: vm-ui-test
description: Test a built Windows desktop app's UI (Win32, WinForms, WPF, WinRT) with real clicks, assertions and screenshots in a clean Hyper-V VM clone.
when_to_use: Verify real UI behavior of a built app, capture app screenshots, or check an installer-built binary starts in a pristine Windows.
---

# VM UI Test (Hyper-V + WinAppDriver)

Goal: prove a built Windows app's UI works — real clicks, real state assertions, screenshot evidence — inside a clean disposable VM clone, fully automated from the host.

## Preconditions

1. Hyper-V role enabled. The host user is in `Hyper-V Administrators`, or the shell is elevated. Maintenance that changes the golden image needs elevation; daily clone/test/cleanup runs should not.
2. A frozen golden Windows image (Windows 11 Pro/Enterprise recommended) with WinAppDriver installed, autologon for an isolated lab account, Windows Update off, and a fixed pagefile. Keep the golden disk read-only and its VM `Off`; clones use differencing disks.
3. Guest credentials belong to an isolated lab only. Do not reuse real accounts.
4. Host tooling only if you rebuild probe apps (dotnet SDK for WinForms, a native C compiler for the Win32 probe).

## Hard rules (each was a real failure once)

- Run maintenance scripts that mutate the golden image in an elevated shell. Never rely on `$env:TEMP` across elevation: elevated PowerShell has a different profile, so use absolute paths.
- Transfer files host→guest in chunks over PowerShell Direct (for example 256 KB parts) and verify the remote length. `Copy-Item -ToVM` does not exist on Windows 11 client.
- WinAppDriver locators: `accessibility id` = AutomationId (WinForms `control.Name`), `name` = window text, `class name` = Win32 window class. Strategy `id` is not AutomationId and does not work.
- Freshly shown windows lose UI events: never blind-click N times. Pattern: act → read state → re-click until the expected state appears.
- `Register-ScheduledTask` always with `-Action`; without it the cmdlet prompts interactively and hangs a PowerShell Direct session forever.
- Console apps and scheduled tasks pollute screenshots: start them hidden (`powershell -WindowStyle Hidden` wrapper) and switch the guest to conhost if needed.
- After the run: stop and unregister clones, delete differencing disks, keep the golden parent read-only and `Off`, and keep enough free disk for the next clone.
- Never open VMConnect for an automated run. A headless clone has no host window and steals no focus or mouse. Screenshots are taken inside the guest (`CopyFromScreen`). The only focus-stealing step is UAC.
- Hyper-V has no Windows-Sandbox-style single-instance limit: separate projects use separate `<slug>-<runid>-NN` clones. The practical limits are free RAM (for example 4 GB per clone plus 2 GB headroom) and disk. Serialize runs of the same project with a per-project lock (PID + TTL); never touch another project's VM.

## Workflow A — UI-test an app in a clean clone

1. Create a clone on a differencing disk, start it, and wait for autologon (tens of seconds).
2. Deploy the built exe(s) into the guest via PowerShell Direct: chunked byte transfer, then verify the remote file length.
3. Start WinAppDriver inside the guest. Attach a session to the already-running app window (`appTopLevelWindow`), find elements, click, read state, and assert. Classic `HMENU` menus are still best driven by `WM_SYSCOMMAND`/`SC_KEYMENU` and checked structurally with `GetMenuItemInfoW`.
4. Take screenshots inside the guest and pull them to the host as bytes before stopping the app. A running process keeps its log open: close or kill it in `finally`, and pull the result JSON before the log.
5. Delete the clone; keep artifacts on the host.

## Workflow B — probe self-test

Deploy bundled probe apps (a WinForms app and a native Win32 app) and expect PASS×2. Run this first whenever the lab looks broken; it separates "the app is broken" from "the lab is broken".

## Golden image maintenance (rare)

Set the golden disk read-only off → boot the golden VM → change things via PowerShell Direct → stop the VM → set read-only on. Never boot clones while the parent is writable. If the golden image is lost, rebuilding it from an ISO and an unattended answer file is a separate, larger task.

Known quirk: a fresh unattended Windows 11 24H2 install may lack the Print-to-PDF driver even when the optional feature is enabled. `Get-PrinterDriver` comes back empty and both `Add-PrinterDriver`/`Add-Printer` fail with "driver does not exist in the driver store". Stage the driver INF from the host DriverStore, `pnputil /add-driver <inf> /install`, then add the driver and printer explicitly.

## Notes

- The host-side helper scripts are intentionally not included in this example: they encode local paths, VM names, credentials and project locks. Keep them in your own lab repository and adapt the workflow above.
- This skill assumes one project per clone and one clone per run. Persisting a single VM for a workday (create in the morning, reuse, delete in the evening) saves the boot time but requires resetting guest state between runs.
