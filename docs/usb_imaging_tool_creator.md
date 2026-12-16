---
title: USB Imaging Tool Creator
nav_order: 2
prev_url: /create_pemedia.html
prev_label: Create PE Media
parent: Helper Scripts
---
# USB Imaging Tool Creator

Use `USBImagingToolCreator.ps1` to create deployment USB drives from an existing WinPE deployment ISO and staged FFU files. The script is standalone, so technicians can run it without installing FFU Builder or the Windows ADK.

## Prerequisites

- Use [PowerShell 7.6 or later](/FFU/prerequisites.html) on Windows. Run PowerShell as administrator to create USB drives.
- Have a WinPE deployment ISO available. If you need one, see [Create PE Media](/FFU/create_pemedia.html).
- Make sure you can write to the folder that contains the script. The script saves its log there, including when you run it from a network share.

## Stage the files

Stage the script and the files you want to copy in a local folder or on a network share. By default, the script looks for asset folders beside the script file. The following layout uses those defaults:

```text
\\Server\FFUStaging\
  USBImagingToolCreator.ps1
  WinPE_FFU_Deploy_x64.iso
  FFU\
    Windows11.ffu
  Drivers\
    Dell\
      Latitude 7420.wim
    HP\
      EliteBook 840 G8.wim
```

The ISO does not have to be in the staging folder. Set `-DeployISOPath` to a local or network path that Windows can access and mount with [`Mount-DiskImage`](https://learn.microsoft.com/en-us/powershell/module/storage/mount-diskimage).

If your asset folders are not beside the script, set `-StagingRoot` to their parent folder. The script looks there for `FFU`, `Drivers`, `PPKG`, `Unattend`, and `Autopilot`. To use a different location for just one folder, pass its path explicitly, for example with `-DriversFolder`.

## Choose what to copy

The script copies the WinPE files from the ISO to the `Boot` partition. It copies FFU images and any optional deployment files to the `Deploy` partition.

### FFU images and drivers

By default, the script copies all `.ffu` files from `FFUFolder` and its subfolders. Use `-FFUFiles` to select specific files, including files outside that folder. The files must have distinct names because they all go in the root of the `Deploy` partition. If no FFU is available, the script stops before erasing any disk. Set `-CopyFFU:$false` to create media without an FFU.

The script copies staged drivers if they are present. Use `-DriverModels` to select one or more `Make\Model` names without the `.wim` extension. Selected folders and WIMs keep their relative paths under `Drivers`, and only the applicable `DriverMapping.json` entries are copied. Set `-CopyDrivers:$false` to skip copying drivers.

### Provisioning packages, Autopilot profiles, and Unattend

Enable these options only for the files you want to include:

| Content | Parameter | Source |
| --- | --- | --- |
| Provisioning packages | `-CopyPPKG:$true` | At least one nonempty `.ppkg` file at the root of `PPKGFolder`. |
| Autopilot profiles | `-CopyAutopilot:$true` | At least one nonempty `.json` file at the root of `AutopilotFolder`. |
| Unattend answer file | `-CopyUnattend:$true` | `unattend_x64.xml` or `unattend_arm64.xml` in `UnattendFolder`, based on `-WindowsArch`. The default is `x64`. |

The script stages the answer file as `Unattend\Unattend.xml` on the `Deploy` partition. To use a different source file, set `-UnattendX64FilePath` or `-UnattendArm64FilePath` for the selected architecture.

With `-CopyUnattend` enabled, use the same [device naming options as FFU Builder](/FFU/build.html#device-naming-expander). `-DeviceNamingMode` accepts `Legacy` (default), `None`, `Prompt`, `Template`, `Prefixes`, or `SerialComputerNames`. These settings change only the staged files:

- **Template:** Set `-DeviceNameTemplate` to a fixed name or a template containing `%serial%`.
- **Prefixes:** Set `-DeviceNamePrefixes` to a list or use `-DeviceNamePrefixesPath` to specify a file. The default source is `prefixes.txt` in `UnattendFolder`.
- **SerialComputerNames:** Set `-DeviceNameSerialComputerNames` to the CSV lines or use `-DeviceNameSerialComputerNamesPath` to specify a file. The default source is `SerialComputerNames.csv` in `UnattendFolder`.

## Select USB drives and preview the build

{: .warning-title}

> Warning
>
> The script erases **all data on every selected disk**. Preview the build and verify the target drives before confirming.

Start with `-WhatIf` to see which files and drives the script would use. The preview does not mount the ISO, change AutoPlay, or write to disk. From the folder that contains the script, run:

```powershell
.\USBImagingToolCreator.ps1 -DeployISOPath '\\Server\FFUStaging\WinPE_FFU_Deploy_x64.iso' -WhatIf
```

If your ISO and driver library are separate from the staging folder, preview with their paths:

```powershell
.\USBImagingToolCreator.ps1 -DeployISOPath 'C:\Media\WinPE_FFU_Deploy_x64.iso' `
    -StagingRoot '\\Server\FFUStaging' -DriversFolder '\\Server\DriverLibrary' -WhatIf
```

Without a disk selector, the preview lists all eligible removable USB drives. Set `-AllowExternalHardDiskMedia:$true` to include eligible external USB hard disks and SSDs. With this option enabled, selecting all drives includes both types.

Use the disk numbers in the preview to select drives for this run with `-USBDriveNumbers`. For example, to preview specific disks and driver models, run:

```powershell
.\USBImagingToolCreator.ps1 -DeployISOPath '\\Server\FFUStaging\WinPE_FFU_Deploy_x64.iso' `
    -USBDriveNumbers 3,5 -DriverModels 'Dell\Latitude 7420','HP\EliteBook 840 G8' -WhatIf
```

### Build without prompts

Use `-AllUSBDrives` to skip the drive selection prompt and `-Confirm:$false` to skip erase confirmation. Add `-AllowExternalHardDiskMedia:$true` to select both removable and external USB drives. By default, only removable USB drives are eligible.

**The command below erases every eligible drive of both types without prompting.** Add `-WhatIf` to verify the target drives first. Run without `-WhatIf` only when every listed drive can be erased.

```powershell
.\USBImagingToolCreator.ps1 -DeployISOPath '\\Server\FFUStaging\WinPE_FFU_Deploy_x64.iso' `
    -AllUSBDrives -AllowExternalHardDiskMedia:$true -Confirm:$false
```

## Build the USB drives

1. After checking the preview, run the same command without `-WhatIf`. If you did not specify a disk selector, enter one or more disk numbers separated by commas, or type **A** or press **Enter** to select every drive shown. Use `-AllUSBDrives` to select every eligible drive without the selection prompt.
2. If prompted, review the disk numbers, models, and sizes in the erase confirmation. It lists each disk on a separate line. Confirm only when the list matches the drives you want to erase.
3. Keep the selected drives attached until the script reports that it has finished. The console shows when each copy or generated-file write starts and completes. It ends with the number of USB drives created or an error.

When the build starts, the script mounts and validates the ISO. Each selected disk is rebuilt as MBR with an active 2 GiB FAT32 `Boot` partition and an NTFS `Deploy` partition. The source ISO and files stay in place.

`-MaxUSBDrives` controls how many drives the script builds at the same time. The default is `5`; set it to `0` to build all selected drives concurrently. The script processes every selected disk even if the limit is lower than the number selected.

Use `-DisableAutoPlay` to turn off AutoPlay for the current user during the build. The script restores the previous setting afterward.

### Review the build log

The script saves `USBImagingToolCreator.log` in its own folder and prints the log path. Each build replaces the previous log. A preview or config export leaves it untouched.

After printing the log path, the script shows the ISO, the files selected for copying, and the selected drives in the console. The summary labels items by type, such as `FFU:` and `Drivers:`, and the copy messages show their destinations.

The log records those details along with the effective settings under `[VAR]` and each disk's final status. Timestamps use the same local date and time format as FFU Builder and its UI. Inline serial-to-computer-name mappings appear as a line count. If a disk fails, check its error in the log before retrying it.

## Save and reuse settings

Use `-ExportConfigFile` to save settings for another run without mounting the ISO or creating USB drives:

```powershell
.\USBImagingToolCreator.ps1 -DeployISOPath 'C:\Media\WinPE_FFU_Deploy_x64.iso' `
    -StagingRoot '\\Server\FFUStaging' -ExportConfigFile .\USBConfig.json
```

You can also start with `FFUDevelopment\config\Sample_USBImagingToolCreator.json`, which lists every JSON setting at its default. Set `DeployISOPath` in the file or pass `-DeployISOPath` on the command line. Leave other `null` values unchanged unless you need an override. For example, `"StagingRoot": null` uses the script directory.

Load the saved settings with `-ConfigFile` and preview the build before creating media:

```powershell
.\USBImagingToolCreator.ps1 -ConfigFile .\USBConfig.json -WhatIf
```

Once you verify the files and drives, run the command again without `-WhatIf`.

JSON keys use parameter names without the leading `-`. Explicit command-line values override JSON settings. Relative paths in JSON are resolved from the config file's folder; relative command-line paths are resolved from your current directory.

### Save a USB drive selection

Disk numbers can change when you reconnect drives, so they are not saved in JSON. To reuse a selection, add a `USBDriveList` object to the config. Use the model names and UniqueIds shown by the script. Use an array to list multiple drives of the same model:

```json
{
    "USBDriveList": {
        "Example USB Device": ["first-unique-id", "second-unique-id"]
    }
}
```

If a saved drive is missing, matches more than one disk, or is ineligible, the script stops instead of substituting another disk. A command-line disk selector replaces the saved selection. Saving a drive selection does not skip the erase confirmation.

For all options and defaults, see [USBImagingToolCreator.ps1 parameters](/FFU/parameters_reference.html#usbimagingtoolcreatorps1-parameters).

{% include page_nav.html %}
