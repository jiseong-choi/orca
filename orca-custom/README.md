# Orca Custom

Personal Apple Silicon and Windows x64 builds of [Orca](https://github.com/stablyai/orca). The base release and the official Mac archive checksum are recorded in `base.json`. Each update brings forward the renderer changes with a three-way merge, keeping this branch's build recipe separate from upstream CI. A conflict stops publication. The Mac checks for stable releases every six hours.

- Independent linked chat tabs from [PR 78494](https://github.com/stablyai/orca/pull/78494), commit 1238104cb.
- Workspace grid based on [hyun-seung's PR 76832](https://github.com/stablyai/orca/pull/76832), commit 615531c77. Original authors retain their rights under the repository license.

Pushes to `custom` build both platforms from the same commit. The [GitHub release](https://github.com/jiseong-choi/orca/releases/latest) includes `Orca-Custom-arm64.zip` and `Orca-Custom-windows-x64.exe` once both builds pass. The Mac package verifies the vendor archive and signature before assembling and signing locally. The Windows installer is unsigned and uses the Custom release's own update task. Both builds keep the Orca profile identity. Back up the profile before changing versions, and use the matching backup if a rollback requires it.

## Windows automatic updates

After installing the Windows x64 package, run this once from the repository checkout in your Windows account.

```powershell
powershell.exe -NoProfile -File .\orca-custom\windows-updater\Install-OrcaCustomUpdateTask.ps1
```

The `Orca Custom Windows Updates` scheduled task checks the fork's published releases at sign-in and every 30 minutes while you are signed in. It verifies the installer against the SHA-256 digest published by GitHub and waits for Orca to exit before installing. The task runs under your account with limited privileges.

To check for an update without installing it, run the installed updater in check mode.

```powershell
powershell.exe -NoProfile -File "$env:LOCALAPPDATA\Orca\custom-updater\Update-OrcaCustom.ps1" -Check
```
