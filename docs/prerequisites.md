---
title: Prerequisites
nav_order: 1
prev_url: /
prev_label: Home
next_url: /quickstart.html
next_label: Quick Start
---
# Prerequisites

## Recommendations

If possible, use an unmanaged Windows 11 or Windows Server machine. In some environments we see security software (AV, EDR, Firewall, etc.) get in the way and cause issues with FFU Builder successfully completing a build.

### Disk space

FFU Builder creates a 50GB dynamic VHDX disk by default which can be configured larger if that's not big enough. When the latest updated Windows media is installed to the VHDX, the VHDX size by itself will be about 15GB or so. If you service the media with the latest CU, that could grow the VHDX by double (~30GB in this case). If you install Office, additional applications, drivers, etc. the VHDX can get large quick. The FFU capture process will compress the size significantly, but between the VHDX size, the Windows media, the application and driver source content, the captured FFU, WinPE, etc. you can easily have over 100GB of used space.

So err on the side of having more free disk space. **Recommended to have at least 100GB free disk space**.

## Enable Hyper-V

Follow the guide linked below to install Hyper-V on Windows client or Server

[Install Hyper-V in Windows and Windows Server \| Microsoft Learn](https://learn.microsoft.com/en-us/windows-server/virtualization/hyper-v/get-started/Install-Hyper-V?tabs=gui&pivots=windows)

## Install PowerShell 7

Use **PowerShell 7.6 LTS installed with the MSI** for FFU Builder. For a new installation, use WinGet with the `wix` installer type:

```powershell
winget install --id Microsoft.PowerShell --source winget --installer-type wix
```

The `wix` filter skips releases that don't have an MSI, including [PowerShell 7.7](https://learn.microsoft.com/en-us/powershell/scripting/install/install-powershell-on-windows?view=powershell-7.7#install-powershell-using-winget).

If PowerShell 7.7 MSIX is already installed, WinGet can report **No available upgrade found**, even when you specify a 7.6 version. Both installers use the same WinGet package ID, so WinGet checks for an upgrade instead of installing the MSI alongside MSIX. If that happens or WinGet is unavailable, download and run the Windows MSI for your architecture (`win-x64.msi` or `win-arm64.msi`) from the latest 7.6.x release on the [PowerShell releases page](https://github.com/PowerShell/PowerShell/releases).

**Do not use the MSIX package** from the Microsoft Store or WinGet. MSIX registry virtualization prevents DISM from working in that PowerShell session. You can keep the MSIX version for other work and use the 7.6 LTS MSI side by side for FFU Builder.

## Create Hyper-V Switch

Once Hyper-V has been enabled and you have rebooted, create either an external or internal switch. An external switch is preferred, but an internal switch can be used.

## Download and Extract the Latest Release

If you haven't [downloaded the latest release yet, do so](https://github.com/rbalsleyMSFT/FFU/releases)

Once downloaded, open the zip file and copy the content of the FFUDevelopment folder to `C:\FFUDevelopment`. You can use another location, just be sure set your FFUDevelopmentPath to the new location (e.g. `D:\FFUDevelopment`).

After extraction, you most likely will need to unblock the files as they'll be tagged with the mark of the web. In PowerShell run:

`dir "C:\FFUDevelopment" -Recurse | Unblock-File`

Replace `C:\FFUDevelopment` with the path you extracted the files to.

## Running BuildFFUVM_UI.ps1

Open Windows PowerShell as administrator and start the PowerShell 7.6 LTS MSI executable by full path. For the default per-machine install and FFU extraction paths, run:

```powershell
& "$env:ProgramFiles\PowerShell\7\pwsh.exe" -File 'C:\FFUDevelopment\BuildFFUVM_UI.ps1'
```

Adjust the paths if you installed PowerShell or extracted FFU to a different folder. If both MSI and MSIX are installed, use the full executable path rather than `pwsh`, which might launch the MSIX version.

If all went well, you should see the FFU Builder UI

![1776376971272](image/prerequisites/1776376971272.png)

{% include page_nav.html %}
