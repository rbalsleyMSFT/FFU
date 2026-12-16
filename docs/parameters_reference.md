---
title: Parameters Reference
nav_order: 1
parent: Reference
prev_url: /reference.html
prev_label: Reference
---
# Parameters Reference

## BuildFFUVM.ps1 Parameter Reference

This table lists all top-level parameters in BuildFFUVM.ps1.

<style>
.parameters-reference-table th:first-child,
.parameters-reference-table td:first-child {
    white-space: nowrap;
}
</style>

| Parameter | Type | UI Control | Description |
| --- | --- | --- | --- |
| -AdditionalFFUFiles | string[] | Copy Additional FFU Files + Additional FFU Files list | Array of full file paths to existing FFU files that should also be copied to the deployment USB when -CopyAdditionalFFUFiles is set to $true. |
| -AdditionalDataPartitions | object[] | Disk Layout | Creates optional data partitions after the base Windows layout. Recovery normally remains before data partitions unless -CreateRecoveryPartition is $false. Each item supports Name, Label, DriveLetter, SizeBytes or SizeGB, FillRemaining, FileSystem, and PersistDriveLetter. DriveLetter must be D through Z and is always used in an application build VM. Only one item can use FillRemaining. PersistDriveLetter defaults to $false; unchecked partitions receive the next available physical-device letter from D upward. |
| -AddPEDriversToWinRE | bool | Add PE Drivers to WinRE | Adds the selected PE drivers to WinRE.wim. Requires -CopyPEDrivers. Uses the Drivers folder when -UseDriversAsPEDrivers is $true; otherwise uses the PE Drivers folder. Default is $false. |
| -AllowExternalHardDiskMedia | bool | Allow External Hard Disk Media | When set to $true, will allow the use of media identified as External Hard Disk media via WMI class Win32_DiskDrive. Default is not defined. |
| -AllowVHDXCaching | bool | Allow VHDX Caching | When set to $true, will cache the VHDX file to the $FFUDevelopmentPath\VHDXCache folder and create a config json file that will keep track of the Windows build information, the updates installed, and the logical sector byte size information. Default is $false. |
| -AppListPath | string | AppList.json Path | Path to a JSON file containing a list of applications to install using WinGet. Default is $FFUDevelopmentPath\Apps\AppList.json. |
| -AppsScriptVariables | hashtable | Define Apps Script Variables + Apps Script Variables list | When passed a hashtable, the script will create an AppsScriptVariables.json file in the OrchestrationPath. This file will be used to pass variables to the Apps script. The hashtable should contain key-value pairs where the key is the variable name and the value is the variable value. |
| -BitsPriority | string | BITS Priority | BITS transfer priority used for downloads. Accepted values are 'Foreground', 'High', 'Normal', and 'Low'. Default is 'Normal'. |
| -BuildUSBDrive | bool | Build USB Drive | When set to $true, will partition and format a USB drive and copy the captured FFU to the drive. |
| -CacheWinREInVHDX | bool | Cache WinRE.wim in VHDX | Saves the driver-serviced WinRE image in a VHDX cache when -AddPEDriversToWinRE and -AllowVHDXCaching are $true. A matching previously serviced cache can still be reused when this option is $false. Default is $false. |
| -Cleanup | switch | Monitor cancel build action (no direct control) | Switch to run cleanup-only mode. When specified, the script performs cleanup and exits without starting a new build. |
| -CleanupAppsISO | bool | Cleanup Apps ISO | When set to $true, will remove the Apps ISO after the FFU has been captured. Default is $true. |
| -CleanupCurrentRunDownloads | bool | Monitor cancel prompt option (no direct control) | When set to $true, cleanup mode will remove downloads created during the current run and restore backed up run JSON files. Default is $false. |
| -CleanupDeployISO | bool | Cleanup Deploy ISO | When set to $true, will remove the WinPE deployment ISO after the FFU has been captured. Default is $true. |
| -CleanupDrivers | bool | Cleanup Drivers | When set to $true, will remove the drivers folder after the FFU has been captured. Default is $true. |
| -CompactOS | bool | Compact OS | When set to $true, will compact the OS when building the FFU. Default is $true. |
| -CompressDownloadedDriversToWim | bool | Compress Driver Model Folder to WIM | When set to $true, compresses downloaded drivers into a WIM file. Default is $false. |
| -ConfigFile | string | Load Config File | Path to a JSON file containing parameters to use for the script. Default is $null. |
| -CopyAdditionalFFUFiles | bool | Copy Additional FFU Files | When set to $true, enables copying additional FFU files from $FFUDevelopmentPath\FFU to the deployment USB alongside the current build output. |
| -CopyAutopilot | bool | Copy Autopilot Profile | When set to $true, will copy the $FFUDevelopmentPath\Autopilot folder to the Deployment partition of the USB drive. Default is $false. |
| -CopyDrivers | bool | Copy Drivers to USB drive | When set to $true, will copy the drivers from the $FFUDevelopmentPath\Drivers folder to the Drivers folder on the deploy partition of the USB drive. Default is $false. |
| -CopyPEDrivers | bool | Copy PE Drivers | When set to $true, enables adding WinPE drivers. By default copies drivers from $FFUDevelopmentPath\PEDrivers to the WinPE deployment media unless -UseDriversAsPEDrivers is also $true. |
| -CopyPPKG | bool | Copy Provisioning Package | When set to $true, will copy the provisioning package from the $FFUDevelopmentPath\PPKG folder to the Deployment partition of the USB drive. Default is $false. |
| -CopyUnattend | bool | Copy Unattend.xml | When set to $true, stages the selected architecture-specific unattend XML file as Unattend.xml on the Deployment partition of the USB drive. Cannot be used together with -InjectUnattend. Default is $false. |
| -CreateDeploymentMedia | bool | Create Deployment Media | When set to $true, this will create WinPE deployment media for use when deploying to a physical device. |
| -CreateRecoveryPartition | bool | Disk Layout | Controls whether the Recovery partition is created in the FFU VHDX. Default is $true. In the UI, remove the Recovery row to save $false and use Restore Recovery to add it back. |
| -CustomFFUNameTemplate | string | Custom FFU Name Template | Sets a custom FFU output name with placeholders. Allowed placeholders are: {WindowsRelease}, {WindowsVersion}, {WindowsArch}, {SKU}, {BuildDate}, {yyyy}, {MM}, {dd}, {H}, {hh}, {mm}, {tt}. |
| -DeviceNamePrefixes | string[] | Specify a list of Prefixes | Sets the prefixes used when DeviceNamingMode is Prefixes. Each entry becomes a line in prefixes.txt on the deployment media. |
| -DeviceNamePrefixesPath | string | Prefixes File Path | Path to the source prefixes file used for legacy copy or when -DeviceNamePrefixes is not supplied. Default is $FFUDevelopmentPath\Unattend\prefixes.txt. |
| -DeviceNameSerialComputerNames | string[] | Specify Serial to Device Name Mapping | Sets the CSV content used when DeviceNamingMode is SerialComputerNames. The content must include SerialNumber and ComputerName headers, and the staged file is written as SerialComputerNames.csv on the deployment media. |
| -DeviceNameSerialComputerNamesPath | string | Serial Computer Names CSV Mapping File Path | Path to the source CSV file used when DeviceNamingMode is SerialComputerNames and -DeviceNameSerialComputerNames is not supplied. Default is $FFUDevelopmentPath\Unattend\SerialComputerNames.csv. |
| -DeviceNameTemplate | string | Specify Device Name | Sets the device name used when DeviceNamingMode is Template. Supports a static name or the %serial% token when -CopyUnattend is used. |
| -DeviceNamingMode | string | Device Naming expander | Controls how device naming is handled when unattend content is copied to USB media or injected into the FFU. Accepted values are Legacy, None, Prompt, Template, Prefixes, and SerialComputerNames. The UI shows None, Prompt, Template, Prefixes, and SerialComputerNames. When device naming is left untouched in the UI, the generated config does not write DeviceNamingMode, which preserves the script default of Legacy. Prompt rewrites the staged deployment unattend to the existing manual prompt placeholder and requires -CopyUnattend. Prefixes writes prefixes.txt and requires -CopyUnattend. SerialComputerNames writes SerialComputerNames.csv and requires -CopyUnattend. |
| -Disksize | uint64 | Disk Layout: Disk Size (GiB) | Size of the virtual hard disk in bytes. Default is a 50 GiB dynamic disk. |
| -DriversFolder | string | Drivers Folder | Path to the drivers folder. Default is $FFUDevelopmentPath\Drivers. |
| -DriversJsonPath | string | Drivers.json Path | Path to a JSON file that specifies which drivers to download. |
| -DriversTempPath | string | Drivers temporary download path | Temporary folder for driver package and catalog downloads, extraction, and WinRE servicing. Defaults to FFUDrv at the root of the local DriversFolder drive, or the system drive for network folders. Use a local NTFS/ReFS folder without whitespace and at most 41 characters. WinRE uses FFUDrv on the system NTFS drive if the selected folder is on ReFS. |
| -EnableVMNetworking | bool | Enable VM Networking (Experimental) | When set to $true, connects the build VM to the selected Hyper-V switch during provisioning. Default is $false because internet-connected Sysprep is experimental. |
| -ExportConfigFile | string | Save Config File | Path to a JSON file to export the parameters used for the script. |
| -FFUCaptureLocation | string | FFU Capture Location | Path to the folder where the captured FFU will be stored. Default is $FFUDevelopmentPath\FFU. |
| -FFUDevelopmentPath | string | FFU Development Path | Path to the FFU development folder. Default is $PSScriptRoot. |
| -FFUPrefix | string | VM Name Prefix | Prefix for the generated FFU file. Default is _FFU. |
| -Headers | hashtable | CLI only (no UI control) | Headers to use when downloading files. Not recommended to modify. |
| -IgnoreDriverDownloadErrors | bool | Ignore Errors (per model) | When set to $true, skips individual driver download or extraction failures for direct -Make/-Model downloads and reports them in the console and log. At least one usable package must remain. Default is $false. Models supplied through -DriversJsonPath use their own optional IgnoreDriverDownloadErrors Boolean property; this parameter does not override them. |
| -InjectUnattend | bool | Inject Unattend.xml | When set to $true and InstallApps is also $true, stages the selected architecture-specific unattend XML file to $FFUDevelopmentPath\Apps\Unattend\Unattend.xml so sysprep can use it inside the VM. Cannot be used together with -CopyUnattend. Default is $false. |
| -InstallApps | bool | Install Applications | When set to $true, the script will create an Apps.iso file from the $FFUDevelopmentPath\Apps folder. It will also create a VM, mount the Apps.iso, install the apps, sysprep, and capture the VM. When set to $false, the FFU is created from a VHDX file, and no VM is created. |
| -InstallDrivers | bool | Install Drivers to FFU | Install device drivers from the specified $FFUDevelopmentPath\Drivers folder if set to $true. Download the drivers and put them in the Drivers folder. The script will recurse the drivers folder and add the drivers to the FFU. |
| -InstallOffice | bool | Install Office | Install Microsoft Office if set to $true. The script will download the latest ODT and Office files in the $FFUDevelopmentPath\Apps\Office folder and install Office in the FFU via VM. |
| -ISOPath | string | Windows ISO Path | Path to the Windows 10/11 ISO file. |
| -LogicalSectorSizeBytes | uint32 | Logical Sector Size | 512 or 4096 bytes. Default is 512. Changing the UI selection resets the System partition size to the default for the selected sector size. |
| -Make | string | Make | Make of the device to download drivers. Accepted values are: 'Microsoft', 'Dell', 'HP', 'Lenovo'. |
| -MaxUSBDrives | int | Max USB Drives | Maximum number of USB drives to build in parallel. Default is 5. Set to 0 to process all discovered drives (or all selected drives when USBDriveList or selection is used). Actual throttle will never exceed the number of drives discovered. |
| -MediaType | string | Media Type | String value of either 'business' or 'consumer'. This is used to identify which media type to download. Default is 'consumer'. |
| -Memory | uint64 | Memory (GB) | Amount of memory to allocate for the virtual machine. Recommended to use 8GB if possible, especially for Windows 11. Default is 4GB. |
| -Model | string | Driver Models list | Model of the device to download drivers. This is required if Make is set. |
| -MSRPartitionSize | decimal | Disk Layout: MSR Size (MiB) | Optional Microsoft Reserved partition size in bytes. Omit or set to 0 for 16 MiB. Overrides must be at least 16 MiB and a whole multiple of the logical sector size. |
| -OfficeConfigXMLFile | string | Office Configuration XML File | Path to a custom Office configuration XML file to use for installation. |
| -Optimize | bool | Optimize | When set to $true, will optimize the FFU file. Default is $true. |
| -OptimizeFFUPartitionNumber | int | CLI/config only | Optional partition number to pass to DISM /Optimize-FFU /PartitionNumber. Leave as 0 to optimize the Fill Remaining partition, or Windows when no partition uses Fill Remaining. |
| -OSPartitionSize | uint64 | Disk Layout: Windows Size (GiB) | Optional fixed size of the Windows partition in bytes. Leave it at 0 to let Windows use the space remaining after Recovery and fixed-size data partitions are reserved. Set a fixed size when a data partition uses Fill Remaining. Only one partition can fill the remaining space. |
| -OptionalFeatures | string | Optional Features | Provide a semicolon-separated list of Windows optional features you want to include in the FFU (e.g., netfx3;TFTP). |
| -OrchestrationPath | string | Application Path (derived Orchestration path) | Path to the orchestration folder containing scripts that run inside the VM. Default is $FFUDevelopmentPath\Apps\Orchestration. |
| -PEDriversFolder | string | PE Drivers Folder | Path to the folder containing drivers to be injected into the WinPE deployment media. Default is $FFUDevelopmentPath\PEDrivers. |
| -Processors | int | Processors | Number of virtual processors for the virtual machine. Recommended to use at least 4. |
| -ProductKey | string | Product Key | Product key for the Windows edition specified in WindowsSKU. This will overwrite whatever SKU is entered for WindowsSKU. Recommended to use if you want to use a MAK or KMS key to activate Enterprise or Education. If using VL media instead of consumer media, you'll want to enter a MAK or KMS key here. |
| -PromptExternalHardDiskMedia | bool | Prompt for External Hard Disk Media | When set to $true, will prompt the user to confirm the use of media identified as External Hard Disk media via WMI class Win32_DiskDrive. Default is $true. |
| -RecoveryPartitionDriveLetter | string | Disk Layout: Recovery Drive Letter | Drive letter used for the Recovery partition while building the FFU VHDX. Default is R. Ignored when -CreateRecoveryPartition is $false. |
| -RecoveryPartitionSize | uint64 | Disk Layout: Recovery Size (MiB) | Optional fixed size of the Recovery partition in bytes. Leave unset or 0 to calculate it from winre.wim plus buffer space. The minimum is 990 MiB, with at least 250 MiB free after WinRE. Ignored when -CreateRecoveryPartition is $false. |
| -RemoveApps | bool | Remove Apps Folder Content | When set to $true, will remove the application content in the Apps folder after the FFU has been captured. Default is $true. |
| -RemoveDownloadedESD | bool | Remove Downloaded ESD file(s) | When set to $true, downloaded Windows ESD files are automatically deleted after they have been applied. Default is $true. |
| -RemoveFFU | bool | Remove FFU | When set to $true, will remove the FFU file from the $FFUDevelopmentPath\FFU folder after it has been copied to the USB drive. Default is $false. |
| -RemoveUpdates | bool | Remove Downloaded Update Files | When set to $true, will remove the downloaded CU, MSRT, Defender, Edge, OneDrive, and .NET files downloaded. Default is $true. |
| -SystemPartitionDriveLetter | string | Disk Layout: System Drive Letter | Drive letter used for the System partition while building the FFU VHDX. Default is S. |
| -SystemPartitionSize | decimal | Disk Layout: System Size (MiB) | Optional EFI System partition size in bytes. Omit or set to 0 for 260 MiB with 512-byte logical sectors or 300 MiB with 4096-byte logical sectors. The minimums are 200 MiB and 300 MiB, respectively. Overrides must be a whole multiple of the logical sector size. |
| -Threads | int | Threads | Controls the throttle applied to parallel tasks inside the script. Default is 5, matching the UI Threads field, and applies to driver downloads invoked through Invoke-ParallelProcessing. |
| -UnattendArm64FilePath | string | arm64 Unattend File Path | Path to the arm64 unattend XML source file used by Copy Unattend.xml and Inject Unattend.xml. Default is $FFUDevelopmentPath\Unattend\unattend_arm64.xml. |
| -UnattendX64FilePath | string | x64 Unattend File Path | Path to the x64 unattend XML source file used by Copy Unattend.xml and Inject Unattend.xml. Default is $FFUDevelopmentPath\Unattend\unattend_x64.xml. |
| -UpdateADK | bool | Update ADK | When set to $true, the script will check for and install the latest Windows ADK and WinPE add-on if they are not already installed or up-to-date. Default is $true. |
| -UpdateEdge | bool | Update Edge | When set to $true, will download and install the latest Microsoft Edge. Default is $false. |
| -UpdateLatestCU | bool | Update Latest Cumulative Update | When set to $true, will download and install the latest cumulative update. Default is $false. |
| -UpdateLatestDefender | bool | Update Defender | When set to $true, will download and install the latest Windows Defender definitions and Defender platform update. Default is $false. |
| -UpdateLatestMicrocode | bool | Update Latest Microcode (for LTSC/Server 2016/2019) | When set to $true, will download and install the latest microcode updates for applicable Windows releases (e.g., Windows Server 2016/2019, Windows 10 LTSC 2016/2019) into the FFU. Default is $false. |
| -UpdateLatestMSRT | bool | Update Microsoft Software Removal Tool (MSRT) | When set to $true, will download and install the latest Windows Malicious Software Removal Tool. Default is $false. |
| -UpdateLatestNet | bool | Update .NET | When set to $true, will download and install the latest .NET Framework. Default is $false. |
| -UpdateOneDrive | bool | Update OneDrive (Per-Machine) | When set to $true, will download and install the latest OneDrive and install it as a per-machine installation instead of per-user. Default is $false. |
| -UpdatePreviewCU | bool | Update Preview Cumulative Update | When set to $true, will download and install the latest Preview cumulative update. Default is $false. |
| -USBDriveList | hashtable | USB Drives list | A hashtable containing USB drives from win32_diskdrive where:<br>- Key: USB drive model name (partial match supported)<br>- Value: USB drive UniqueId string, or an array of UniqueIds (to support selecting multiple drives with the same model)<br><br>Examples:<br>@{ "SanDisk Ultra" = "1234567890" }<br>@{ "SanDisk Ultra" = @("1234567890", "ABCDEFG"); "Kingston DataTraveler" = "0987654321" } |
| -UseDriversAsPEDrivers | bool | Use Drivers Folder as PE Drivers Source | When set to $true (and -CopyPEDrivers is also $true), bypasses the contents of $FFUDevelopmentPath\PEDrivers and instead builds the WinPE driver set dynamically from the $DriversFolder path, copying only the required WinPE drivers. Has no effect if -CopyPEDrivers is not specified. Default is $false. |
| -UserAgent | string | CLI only (no UI control) | User agent string to use when downloading files. |
| -UserAppListPath | string | Application Path (derived UserAppList.json) | Path to a JSON file containing a list of user-defined applications to install. Default is $FFUDevelopmentPath\Apps\UserAppList.json. |
| -VMLocation | string | VM Location | Default is $FFUDevelopmentPath\VM. This is the location of the VHDX that gets created where Windows will be installed to. |
| -VMSwitchName | string | VM Switch Name + Custom VM Switch Name (when Other selected) | Name of the Hyper-V virtual switch used when -EnableVMNetworking is set to $true. |
| -VMTimeoutMinutes | positive integer | VM Timeout | Maximum time in minutes to monitor the build VM after it starts. Default is 180. Does not apply to VHDX-only builds. |
| -WindowsArch | string | Windows Architecture | String value of 'x86', 'x64', or 'arm64'. This is used to identify which architecture of Windows to download. Default is 'x64'. |
| -WindowsPartitionDriveLetter | string | Disk Layout: Windows Drive Letter | Drive letter used for the Windows partition while building the FFU VHDX. Default is W. |
| -WindowsLang | string | Windows Language | String value in language-region format (e.g., 'en-us'). This is used to identify which language of media to download. Default is 'en-us'. |
| -WindowsRelease | int | Windows Release | Integer value of 10, 11, 2016, 2019, 2021, 2022, 2024, or 2025. This is used to identify which Windows client/LTSC/server release to use. Default is 11. |
| -WindowsSKU | string | Windows SKU | Edition/SKU to install. Accepted values are: 'Home', 'Home N', 'Home Single Language', 'Education', 'Education N', 'Pro', 'Pro N', 'Pro Education', 'Pro Education N', 'Pro for Workstations', 'Pro N for Workstations', 'Enterprise', 'Enterprise N', 'Enterprise 2016 LTSB', 'Enterprise N 2016 LTSB', 'Enterprise LTSC', 'Enterprise N LTSC', 'IoT Enterprise LTSC', 'IoT Enterprise N LTSC', 'Standard', 'Standard (Desktop Experience)', 'Datacenter', 'Datacenter (Desktop Experience)'. |
| -WindowsVersion | string | Windows Version | String value of the Windows version. Defaults to '26h2' for Windows 11. ESD downloads use the latest release; specify the matching version when providing an ISO. |
{: .parameters-reference-table }

### AdditionalDataPartitions Items

Each item supports the following fields:

| Field | Required | Description |
| --- | --- | --- |
| `Name` | Yes | Partition name used in configuration and logs. |
| `Label` | No | Volume label. Defaults to `Name`. |
| `DriveLetter` | Yes | Configured letter from `D` through `Z`, without a colon. It must be unique across the complete build layout and is always used in an application build VM. It is required on a physical device only when `PersistDriveLetter` is `$true`. |
| `SizeBytes` or `SizeGB` | Conditional | Fixed partition size. Omit only when `FillRemaining` is `$true`. |
| `FillRemaining` | No | Uses the remaining VHDX space. Default is `$false`; only one data partition can enable it. |
| `FileSystem` | No | `NTFS` or `ReFS`. Default is `NTFS`. |
| `PersistDriveLetter` | No | When `$true`, requires the configured data letter in deployed Windows. When `$false`, assigns the next available letter from `D` upward. Default is `$false`. The build VM uses the configured letter regardless of this value. Recognized FFU deployment USB letters may be shifted; unrelated occupied letters remain protected. |

`PersistDriveLetter` does not change VHDX cache compatibility. For application builds, temporary runtime artifacts enforce every configured data letter in the build VM after the reusable base has been cached or copied. Before capture, FFU Builder replaces the build-VM manifest with a physical-device manifest for every data partition. Builds without applications stage the physical-device manifest directly when data partitions exist.

## USBImagingToolCreator.ps1 parameters

The examples show arguments to pass to `.\USBImagingToolCreator.ps1`. Replace the sample paths, model names, and disk identifiers with your own. For complete commands, see [Select USB drives and preview the build](/FFU/usb_imaging_tool_creator.html#select-usb-drives-and-preview-the-build).

Explicit command-line values override settings loaded from JSON. In JSON, use parameter names without the leading `-`. Leave `StagingRoot` or settings that default to unset as `null` to keep their default behavior. Relative paths are resolved from the config file's directory for JSON values and from the current directory for command-line values.

| Parameter | Type | Description | Example |
| --- | --- | --- | --- |
| `-AllUSBDrives` | switch | Selects all eligible USB drives without the selection prompt. Includes eligible external USB disks if `-AllowExternalHardDiskMedia` is `$true`. Erase confirmation still applies by default. Command line only. | `-AllUSBDrives` |
| `-AllowExternalHardDiskMedia` | bool | Makes external USB disks eligible for selection, including when selecting all drives. Default is `$false`. | `-AllowExternalHardDiskMedia:$true` |
| `-AutopilotFolder` | string | Path to the staged Autopilot profiles. Defaults to `Autopilot` under `-StagingRoot`. | `-AutopilotFolder 'C:\FFUStaging\Autopilot'` |
| `-ConfigFile` | string | Path to a JSON file containing settings for the script. Command line only. | `-ConfigFile '.\USBConfig.json'` |
| `-CopyAutopilot` | bool | Copies `-AutopilotFolder` to `Deploy\Autopilot`. Requires at least one nonempty `.json` file at the root of the source folder. Default is `$false`. | `-CopyAutopilot:$true` |
| `-CopyDrivers` | bool | Copies staged drivers to `Deploy\Drivers`. Default is `$true`; if the default source folder is absent or copying is disabled, the script creates an empty `Drivers` folder on the USB. | `-CopyDrivers:$false` |
| `-CopyFFU` | bool | Copies selected or discovered FFU files to the root of the Deploy partition. Default is `$true` and requires at least one FFU. Set to `$false` to create media without an FFU. | `-CopyFFU:$false` |
| `-CopyPPKG` | bool | Copies `-PPKGFolder` to `Deploy\PPKG`. Requires at least one nonempty `.ppkg` file at the root of the source folder. Default is `$false`. | `-CopyPPKG:$true` |
| `-CopyUnattend` | bool | Stages the answer file for `-WindowsArch` as `Deploy\Unattend\Unattend.xml`. Default is `$false`. | `-CopyUnattend:$true` |
| `-DeployISOPath` | string | Path to an existing WinPE deploy `.iso` file. Required to create media and can be passed as the first positional argument. The ISO location doesn't determine where assets are found. | `-DeployISOPath 'C:\Media\WinPE_FFU_Deploy_x64.iso'` |
| `-DeviceNamePrefixes` | string[] | List of device name prefixes to stage as `prefixes.txt` in `Prefixes` mode. | `-DeviceNamePrefixes 'LAB','OFFICE'` |
| `-DeviceNamePrefixesPath` | string | Source file for `Legacy` mode or for `Prefixes` mode when no inline list is supplied. Defaults to `prefixes.txt` in `-UnattendFolder`. | `-DeviceNamePrefixesPath 'C:\AnswerFiles\prefixes.txt'` |
| `-DeviceNameSerialComputerNames` | string[] | CSV lines to stage as `SerialComputerNames.csv` in `SerialComputerNames` mode. Include `SerialNumber` and `ComputerName` headers and at least one complete row. | `-DeviceNameSerialComputerNames 'SerialNumber,ComputerName','ABC123,LAB-01'` |
| `-DeviceNameSerialComputerNamesPath` | string | Source CSV for `SerialComputerNames` mode when no inline lines are supplied. Defaults to `SerialComputerNames.csv` in `-UnattendFolder`. | `-DeviceNameSerialComputerNamesPath 'C:\AnswerFiles\SerialComputerNames.csv'` |
| `-DeviceNameTemplate` | string | Name to use in `Template` mode. Accepts a static name or a name containing `%serial%`. | `-DeviceNameTemplate 'LAB-%serial%'` |
| `-DeviceNamingMode` | string | Sets device naming in the staged answer file. Accepts `Legacy` (default), `None`, `Prompt`, `Template`, `Prefixes`, or `SerialComputerNames`. `None` leaves the answer file unchanged. `Prompt`, `Template`, `Prefixes`, and `SerialComputerNames` require `-CopyUnattend` to be `$true`. | `-DeviceNamingMode Prompt` |
| `-DisableAutoPlay` | switch | Temporarily disables AutoPlay for the current user during media creation, then restores the previous setting. Off by default. | `-DisableAutoPlay` |
| `-DriverModels` | string[] | Copies only the specified driver bundles. Include both the make and model as a `Make\Model` path relative to `-DriversFolder`, without a `.wim` extension. Matching folders and WIMs keep their relative paths, and only matching `DriverMapping.json` entries are staged. Omit to copy all staged drivers. | `-DriverModels 'Dell\Latitude 7420','HP\EliteBook 840 G8'` |
| `-DriversFolder` | string | Path to the staged driver bundles. Defaults to `Drivers` under `-StagingRoot`. | `-DriversFolder '\\Server\DriverLibrary'` |
| `-ExportConfigFile` | string | Path to a `.json` file where the script saves the effective settings without creating media. Session-only disk numbers can't be exported. Command line only. | `-ExportConfigFile '.\USBConfig.json'` |
| `-FFUFiles` | string[] | Paths to one or more `.ffu` files to copy instead of scanning `-FFUFolder`. Files can be outside that folder but must have distinct filenames. | `-FFUFiles 'C:\Images\Lab.ffu','C:\Images\Office.ffu'` |
| `-FFUFolder` | string | Folder to scan recursively for `.ffu` files when `-FFUFiles` is omitted. Defaults to `FFU` under `-StagingRoot`. | `-FFUFolder 'C:\Images'` |
| `-MaxUSBDrives` | int | Maximum number of USB drives to build at the same time. Default is `5`. Set to `0` to build all selected drives concurrently. This doesn't limit the total number of drives built. | `-MaxUSBDrives 2` |
| `-PPKGFolder` | string | Path to the staged provisioning packages. Defaults to `PPKG` under `-StagingRoot`. | `-PPKGFolder 'C:\FFUStaging\PPKG'` |
| `-StagingRoot` | string | Root for the default asset folders, independent of the ISO path. Defaults to the script directory. Explicit asset folder paths override this root. | `-StagingRoot '\\Server\FFUStaging'` |
| `-UnattendArm64FilePath` | string | Path to the `arm64` answer file. Defaults to `unattend_arm64.xml` in `-UnattendFolder`. | `-UnattendArm64FilePath 'C:\AnswerFiles\unattend_arm64.xml'` |
| `-UnattendFolder` | string | Path to the staged answer files and device-naming files. Defaults to `Unattend` under `-StagingRoot`. | `-UnattendFolder 'C:\AnswerFiles'` |
| `-UnattendX64FilePath` | string | Path to the `x64` answer file. Defaults to `unattend_x64.xml` in `-UnattendFolder`. | `-UnattendX64FilePath 'C:\AnswerFiles\unattend_x64.xml'` |
| `-USBDriveList` | hashtable | Selects drives by exact model name and one UniqueId or an array of UniqueIds per model. Every entry must match exactly one eligible disk. Omit the list to use another selector or choose drives interactively. | `-USBDriveList @{ 'Example USB Device' = @('first-unique-id','second-unique-id') }` |
| `-USBDriveNumbers` | uint32[] | Selects one or more USB disk numbers for the current run. Command line only. | `-USBDriveNumbers 3,5` |
| `-WindowsArch` | string | Selects the architecture of the answer file and checks for a matching EFI boot loader when `-CopyUnattend` is enabled. Accepts `x64` (default) or `arm64`. | `-WindowsArch arm64` |
{: .parameters-reference-table }

Use only one of `-AllUSBDrives`, `-USBDriveList`, or `-USBDriveNumbers` on the command line. A command-line selector replaces a saved `USBDriveList`.

The script also supports [PowerShell common parameters](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.core/about/about_commonparameters?view=powershell-7.6):

- `-WhatIf` previews the target disks and files without creating media or saving settings. For example: `.\USBImagingToolCreator.ps1 -ConfigFile '.\USBConfig.json' -WhatIf`.
- `-Confirm` prompts before erasure. For example, add `-Confirm:$true` to a build command to require the prompt. The script prompts by default, and disabling confirmation requires an explicit disk selection.

{% include page_nav.html %}
