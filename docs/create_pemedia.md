---
title: Create PE Media
nav_order: 1
prev_url: /helper_scripts.html
prev_label: Helper Scripts
next_url: /usb_imaging_tool_creator.html
next_label: USB Imaging Tool Creator
parent: Helper Scripts
---
# Create PE Media

`Create-PEMedia.ps1` is a standalone helper script that creates WinPE deployment ISO files outside the main build flow.

This is useful when admins need to quickly generate a deploy ISO for a share (or local staging folder) that technicians will use with `USBImagingToolCreator.ps1`.

## Common use case

If your staging location does not already have a deployment ISO, run `Create-PEMedia.ps1` to generate one, then copy that ISO to the staging folder used by your technicians.

## Prerequisites

- Run from an elevated PowerShell session.
- Windows ADK + WinPE add-on must be installed (default path: `C:\Program Files (x86)\Windows Kits\10\`).
- Script should be run from the `FFUDevelopment` folder (or provide explicit paths via parameters).

## Quick start (deploy ISO)

From `FFUDevelopment`, this creates a deploy ISO by default:

```powershell
.\Create-PEMedia.ps1
```

Default output file:

- `.\WinPE_FFU_Deploy_x64.iso`

## Useful commands

Create deploy ISO for x64:

```powershell
.\Create-PEMedia.ps1 -WindowsArch 'x64'
```

Create deploy ISO for ARM64:

```powershell
.\Create-PEMedia.ps1 -WindowsArch 'arm64' -DeployISO "$PSScriptRoot\WinPE_FFU_Deploy_arm64.iso"
```

Create deploy ISO and include PE drivers from `.\PEDrivers`:

```powershell
.\Create-PEMedia.ps1 -CopyPEDrivers $true
```

## Stage output for USB imaging

After creating the deploy ISO, place it in the same staging root used for USB media creation.

Example:

```text
\\Server\FFUStaging\
  WinPE_FFU_Deploy_x64.iso
  FFU\
    <image files>.ffu
  Drivers\
    <optional driver content>
```

Then technicians can run:

```powershell
.\USBImagingToolCreator.ps1 -DeployISOPath "\\Server\FFUStaging\WinPE_FFU_Deploy_x64.iso" -DisableAutoPlay
```

## Use USB or a network share at startup

WinPE asks you to select `Usb` or `Network`. Press Enter to use USB. Network mode connects the share before it runs `ApplyFFU.ps1`.

After you change files in `FFUDevelopment\WinPEDeployFFUFiles`, run this helper again and update your boot media or network boot image. It embeds `ApplyFFU.ps1` at the image root and `startnet.cmd` under `Windows\System32`. For a full FFU build, enable **Create Deployment Media**.

If WinPE needs extra network drivers, put them in `FFUDevelopment\PEDrivers` and run `.\Create-PEMedia.ps1 -CopyPEDrivers $true`. The helper does not add these drivers by default.

To skip the first share-path prompt, set these values in `WinPEDeployFFUFiles\Windows\System32\startnet.cmd` before you rebuild:

```cmd
set "NetworkShare=\\server\deployment"
set "NetworkDrive=Z:"
```

Use your share and an available drive letter. Leave `NetworkShare` empty to ask for it at startup. Use the `net use` prompts for credentials.

For direct network deployment, put FFU files in the share root. The `FFU` subfolder above is for USB media creation. See [Quick Start](/FFU/quickstart.html#deploying-from-a-network-share) for deployment steps and access rights.

## Logging

`Create-PEMedia.ps1` writes log output to:

- `.\Create-PEMedia.log` (or custom path via `-LogFile`)

{% include page_nav.html %}
