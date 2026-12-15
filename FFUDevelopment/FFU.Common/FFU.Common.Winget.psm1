<#
.SYNOPSIS
    Provides functions for interacting with WinGet and the Microsoft Store to find, download, and configure applications.

.DESCRIPTION
    This module contains a set of functions designed to automate application management using the WinGet package manager and the Microsoft Store. 
    It supports checking for and installing WinGet, downloading applications, handling different application types (Win32 and UWP), and generating silent installation commands for Win32 applications. 
    This module is used by both the build script (BuildFFUVM.ps1) and the UI (BuildFFUVM_UI.ps1) to manage application downloads and configuration.
#>
function Get-Application {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory = $true)]
        [string]$AppName,
        [Parameter(Mandatory = $true)]
        [string]$AppId,
        [Parameter(Mandatory = $true)]
        [ValidateSet('winget', 'msstore')]
        [string]$Source,
        [Parameter(Mandatory = $true)]
        [string]$AppsPath,
        [Parameter(Mandatory = $true)]
        [string]$ApplicationArch,
        [string]$WindowsArch,
        [Parameter(Mandatory = $true)]
        [string]$OrchestrationPath,
        [switch]$SkipWin32Json,
		[string]$InstallerArguments
    )

    # Block Company Portal from winget source
    # I refuse to code around the poor packaging of this app
    if ($AppId -eq 'Microsoft.CompanyPortal' -and $Source -eq 'winget') {
        WriteLog "Skipping download of Company Portal from the 'winget' source. This version has packaging inconsistencies. Please use the 'msstore' source instead."
        return 4 # Return specific error code for this case
    }

    # Determine base folder path for checking existence
    $appIsWin32ForCheck = ($Source -eq 'msstore' -and $AppId.StartsWith("XP"))
    $appBaseFolderPathForCheck = ""
    if ($Source -eq 'winget' -or $appIsWin32ForCheck) {
        $appBaseFolderPathForCheck = Join-Path -Path "$AppsPath\Win32" -ChildPath $AppName
    }
    else {
        $appBaseFolderPathForCheck = Join-Path -Path "$AppsPath\MSStore" -ChildPath $AppName
    }

    # Check if the app (any architecture) has already been downloaded by checking for its content folder.
    # This prevents re-downloading if BuildFFUVM.ps1 is run after downloading via the UI.
    if (Test-Path -Path $appBaseFolderPathForCheck -PathType Container) {
        # Check if the folder is not empty.
        if (Get-ChildItem -Path $appBaseFolderPathForCheck -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1) {
            WriteLog "Application '$AppName' appears to be already downloaded as content exists in '$appBaseFolderPathForCheck'. Skipping download."
            
            # Add silent install command(s) only if not skipping JSON generation (build-time scenario)
			$existingResult = 0
            $appIsWin32Existing = ($Source -eq 'winget' -or ($Source -eq 'msstore' -and $AppId.StartsWith('XP')))
            if ($appIsWin32Existing -and -not $SkipWin32Json) {
                $win32BasePath = Join-Path -Path "$AppsPath\Win32" -ChildPath $AppName
                if (Test-Path -Path $win32BasePath -PathType Container) {
                    $archFolders = Get-ChildItem -Path $win32BasePath -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -in @('x86', 'x64', 'arm64') }
                    if ($archFolders) {
                        foreach ($archFolder in $archFolders) {
                            WriteLog "Adding silent install command for pre-downloaded $AppName ($($archFolder.Name)) to $OrchestrationPath\WinGetWin32Apps.json"
							$addResult = Add-Win32SilentInstallCommand -AppFolder $AppName -AppFolderPath $archFolder.FullName -OrchestrationPath $OrchestrationPath -SubFolder $archFolder.Name -InstallerArguments $InstallerArguments -SkipRemoveOnFailure
							if ($addResult -ne 0) { $existingResult = $addResult }
                        }
                    }
                    else {
                        WriteLog "Adding silent install command for pre-downloaded $AppName to $OrchestrationPath\WinGetWin32Apps.json"
						$existingResult = Add-Win32SilentInstallCommand -AppFolder $AppName -AppFolderPath $win32BasePath -OrchestrationPath $OrchestrationPath -InstallerArchitecture $ApplicationArch -InstallerArguments $InstallerArguments -SkipRemoveOnFailure
                    }
                }
            }
            elseif ($appIsWin32Existing -and $SkipWin32Json) {
                WriteLog "Skipping WinGetWin32Apps.json regeneration for pre-downloaded $AppName (UI mode)."
            }
            
			return $existingResult
        }
    }
    
    # Validate app exists in repository
    $wingetSearchResult = Microsoft.WinGet.Client\Find-WinGetPackage -id $AppId -MatchOption Equals -Source $Source -ErrorAction Stop
    if (-not $wingetSearchResult) {
        if ($VerbosePreference -ne 'Continue') {
            Write-Error "$AppName not found in $Source repository."
            Write-Error "Check the AppList.json file and make sure the AppID is correct."
        }
        WriteLog "$AppName not found in $Source repository."
        WriteLog "Check the AppList.json file and make sure the AppID is correct."
        return 1 # Return error code
    }

    # Determine architectures to download (ApplicationArch controls download set; WindowsArch (optional) used later for pruning store installers)
    $architecturesToDownload = if ($ApplicationArch -eq 'x86 x64') { @('x86', 'x64') } else { @($ApplicationArch) }
    $overallResult = 0

    # For msstore, we don't specify architecture, so we only need to loop once.
    if ($Source -eq 'msstore') {
        $architecturesToDownload = @('neutral') # Use a placeholder to loop once
    }

    foreach ($arch in $architecturesToDownload) {
        if ($Source -eq 'msstore') {
            WriteLog "Processing '$AppName' for all architectures."
        }
        else {
            WriteLog "Processing '$AppName' for architecture '$arch'."
        }

        # Determine app type and folder path
        $appIsWin32 = ($Source -eq 'msstore' -and $AppId.StartsWith("XP"))
        $sanitizedAppName = ConvertTo-SafeName -Name $AppName
        if ($sanitizedAppName -ne $AppName) { WriteLog "Sanitized app name: '$AppName' -> '$sanitizedAppName'" }
        if ($Source -eq 'winget' -or $appIsWin32) {
            $appBaseFolderPath = Join-Path -Path "$AppsPath\Win32" -ChildPath $sanitizedAppName
        }
        else {
            $appBaseFolderPath = Join-Path -Path "$AppsPath\MSStore" -ChildPath $sanitizedAppName
        }
        
        # If downloading multiple archs for a Win32 app, create a subfolder
        $appFolderPath = $appBaseFolderPath
        $subFolderForCommand = $null
        if ($architecturesToDownload.Count -gt 1 -and ($Source -eq 'winget' -or $appIsWin32)) {
            $appFolderPath = Join-Path -Path $appBaseFolderPath -ChildPath $arch
            $subFolderForCommand = $arch
        }

        # Create app folder
        New-Item -Path $appFolderPath -ItemType Directory -Force | Out-Null
        
        # Build download parameters and log information
        $downloadParams = @{
            id                = $AppId
            DownloadDirectory = $appFolderPath
            Source            = $Source
        }
        
        if ($Source -ne 'msstore') {
            $downloadParams.Architecture = $arch
            WriteLog "Downloading $AppName for $arch architecture..."
            WriteLog "WinGet command: Export-WinGetPackage -id $AppId -DownloadDirectory `"$appFolderPath`" -Architecture $arch -Source $Source"
        }
        else {
            WriteLog "Downloading $AppName for all architectures..."
            WriteLog 'MSStore app downloads require authentication with an Entra ID account. You may be prompted twice for credentials, once for the app and another for the license file.'
            WriteLog "WinGet command: Export-WinGetPackage -id $AppId -DownloadDirectory `"$appFolderPath`" -Source $Source"
        }
        
        # Download the app
        $wingetDownloadResult = Microsoft.WinGet.Client\Export-WinGetPackage @downloadParams -ErrorAction Stop
        
        # Handle download status
        if ($wingetDownloadResult.status -ne 'Ok') {
            # For winget source, try downloading without architecture if the specified one fails
            if (($Source -eq 'winget') -and ($wingetDownloadResult.status -eq 'NoApplicableInstallers' -or $wingetDownloadResult.status -eq 'NoApplicableInstallerFound')) {
                WriteLog "No installer found for $arch architecture. Attempting to download without specifying architecture..."
                # Remove the architecture parameter and try again
                $downloadParams.Remove('Architecture')
                $wingetDownloadResult = Microsoft.WinGet.Client\Export-WinGetPackage @downloadParams -ErrorAction Stop
            }

            # Re-evaluate status after potential second attempt
            if ($wingetDownloadResult.status -ne 'Ok') {
                # Handle Store-specific publisher restriction error
                if ($Source -eq 'msstore' -and $wingetDownloadResult.ExtendedErrorCode -match '0x8A150084') {
                    $errorMessage = "The Microsoft Store app $AppName does not support downloads by the publisher. Please remove it from the AppList.json. If there's a winget source version of the application, try using that instead. Exiting."
                    WriteLog $errorMessage
                    Remove-Item -Path $appFolderPath -Recurse -Force
                    Write-Error $errorMessage
                    return 3 # Return specific error code for publisher restriction
                }
                # Handle other download failures
                else {
                    $errormsg = "Download failed for $AppName with status: $($wingetDownloadResult.status) $($wingetDownloadResult.ExtendedErrorCode)"
                    WriteLog $errormsg
                    Remove-Item -Path $appFolderPath -Recurse -Force
                    Write-Error $errormsg
                    return 1 # Return generic error code
                }
            }
            else {
                WriteLog "Downloaded $AppName without specifying architecture."
            }
        }
        
        WriteLog "$AppName ($arch) downloaded to $appFolderPath"

        # Handle zip files
        $zipFile = Get-ChildItem -Path $appFolderPath -Filter "*.zip" -File -ErrorAction SilentlyContinue
        if ($zipFile) {
            WriteLog "Found zip file: $($zipFile.FullName). Extracting..."
            Expand-Archive -Path $zipFile.FullName -DestinationPath $appFolderPath -Force
            WriteLog "Extraction complete. Removing zip file."
            Remove-Item -Path $zipFile.FullName -Force
            WriteLog "Zip file removed."
        }
        
        # Handle winget source apps that have appx, appxbundle, msix, or msixbundle extensions but were downloaded to the Win32 folder
        $installerFiles = Get-ChildItem -Path "$appFolderPath\*" -Exclude "*.yaml", "*.xml" -File -ErrorAction SilentlyContinue
        $uwpExtensions = @(".appx", ".appxbundle", ".msix", ".msixbundle")
        $isUwpApp = $false
        if ($installerFiles) {
            foreach ($file in $installerFiles) {
                if ($uwpExtensions -contains $file.Extension) {
                    $isUwpApp = $true
                    break
                }
            }
        }
        
        if ($isUwpApp -and $appFolderPath -match 'Win32') {
			if (-not $SkipWin32Json -and -not [string]::IsNullOrWhiteSpace($InstallerArguments)) {
				WriteLog "Arguments are not applied to '$AppName': MSIX/AppX provisioning does not run a Win32 installer."
			}
            # Handle UWP apps
            $NewAppPath = "$AppsPath\MSStore\$AppName"
            WriteLog "$AppName is a UWP app. Moving to $NewAppPath"
            WriteLog "Creating $NewAppPath"
            New-Item -Path "$AppsPath\MSStore\$AppName" -ItemType Directory -Force | Out-Null
            WriteLog "Moving $AppName to $NewAppPath"
            Move-Item -Path "$appFolderPath\*" -Destination "$AppsPath\MSStore\$AppName" -Force
            WriteLog "Removing $appFolderPath"
            Remove-Item -Path $appFolderPath -Force -Recurse
            WriteLog "$AppName moved to $NewAppPath"
            $result = 0  # Success for UWP app
        }
        # If app is in Win32 folder, add dependency entries (if any) and then add the parent silent install command
        elseif ($appFolderPath -match 'Win32') {
            if (-not $SkipWin32Json) {
                # Add dependency install commands first (de-duped). Fail if any dependency cannot be processed.
                $depResult = Add-Win32DependencySilentInstallCommands -ParentAppName $AppName -ParentAppFolderPath $appFolderPath -OrchestrationPath $OrchestrationPath -SubFolder $subFolderForCommand
                if ($depResult -ne 0) {
                    WriteLog "Dependency processing failed for '$AppName'. The app will not be added to WinGetWin32Apps.json."
                    $result = 5
                }
                else {
                    WriteLog "$AppName is a Win32 app. Adding silent install command to $OrchestrationPath\WinGetWin32Apps.json"
					$result = Add-Win32SilentInstallCommand -AppFolder $AppName -AppFolderPath $appFolderPath -OrchestrationPath $OrchestrationPath -SubFolder $subFolderForCommand -InstallerArchitecture $arch -InstallerArguments $InstallerArguments
                }
            }
            else {
                WriteLog "$AppName is a Win32 app. Skipping WinGetWin32Apps.json generation (UI mode)."
                $result = 0
            }
        }
        else {
            # For any other case, set result to 0 (success)
            $result = 0
        }
        
        if ($result -ne 0) { $overallResult = $result }

        # Handle MSStore specific post-processing
        if ($Source -eq 'msstore' -and $appFolderPath -match 'MSStore') {
            # Handle ARM64-specific dependencies
            if ($arch -eq 'ARM64') {
                WriteLog 'Windows architecture is ARM64. Removing dependencies that are not ARM64.'
                $dependencies = Get-ChildItem -Path "$appFolderPath\Dependencies" -ErrorAction SilentlyContinue
                if ($dependencies) {
                    foreach ($dependency in $dependencies) {
                        if ($dependency.Name -notmatch 'ARM64') {
                            WriteLog "Removing dependency file $($dependency.FullName)"
                            Remove-Item -Path $dependency.FullName -Recurse -Force
                        }
                    }
                }
            }
            
            # Clean up multiple versions honoring WindowsArch (pruning target; keep only one installer)
            WriteLog "$AppName has completed downloading. Evaluating installer set for pruning."
            $packages = Get-ChildItem -Path "$appFolderPath\*" -Exclude "Dependencies\*", "*.xml", "*.yaml" -File -ErrorAction Stop
            if ($packages.Count -gt 1 -and $WindowsArch) {
                WriteLog "WindowsArch pruning target provided: $WindowsArch"
                # Detect universal bundles (contain x86,x64,arm64 in name)
                $universalCandidates = $packages | Where-Object {
                    $base = $_.BaseName
                    # Split base name into tokens to avoid partial matches (e.g. arm inside arm64)
                    $tokens = ($base -split '[\.\-_]') | ForEach-Object { $_.ToLower() }
                    # Architecture tokens we recognize
                    $archTokens = @('x86', 'x64', 'arm', 'arm64')
                    # Distinct matched architecture tokens
                    $matched = $tokens | Where-Object { $_ -in $archTokens } | Select-Object -Unique
                    if ($matched.Count -ge 2) {
                        WriteLog "Multi-architecture bundle detected: $base (tokens: $($matched -join ', '))"
                        $true
                    }
                    else {
                        $false
                    }
                }
                if ($universalCandidates) {
                    WriteLog "Universal bundle candidate(s) detected: $($universalCandidates.Name -join ', ')"
                    $candidateSet = $universalCandidates
                }
                else {
                    $archToken = switch -Regex ($WindowsArch.ToLower()) {
                        '^x64$' { 'x64' ; break }
                        '^x86$' { 'x86' ; break }
                        '^arm64$' { 'arm64' ; break }
                        default { $WindowsArch.ToLower() }
                    }
                    $archMatches = $packages | Where-Object { $_.BaseName -match "(?i)$archToken" }
                    if ($archMatches) {
                        WriteLog "Architecture-specific candidates matching '$archToken': $($archMatches.Name -join ', ')"
                        $candidateSet = $archMatches
                    }
                    else {
                        WriteLog "No installer filename matched '$archToken'. Falling back to all installers."
                        $candidateSet = $packages
                    }
                }
                # From candidate set, choose latest by signature date
                $latestPackage = $candidateSet | Sort-Object { (Get-AuthenticodeSignature $_.FullName).SignerCertificate.NotBefore } -Descending | Select-Object -First 1
                WriteLog "Retaining installer: $($latestPackage.Name)"
                foreach ($package in $packages) {
                    if ($package.FullName -ne $latestPackage.FullName) {
                        try {
                            WriteLog "Removing $($package.FullName)"
                            Remove-Item -Path $package.FullName -Force
                        }
                        catch {
                            WriteLog "Failed to delete: $($package.FullName) - $_"
                            throw $_
                        }
                    }
                }
            }
            elseif ($packages.Count -gt 1) {
                WriteLog "Multiple installers present but no WindowsArch pruning target supplied. Using original latest-version logic."
                $latestPackage = $packages | Sort-Object { (Get-AuthenticodeSignature $_.FullName).SignerCertificate.NotBefore } -Descending | Select-Object -First 1
                WriteLog "Retaining latest by signature date: $($latestPackage.Name)"
                foreach ($package in $packages) {
                    if ($package.FullName -ne $latestPackage.FullName) {
                        try {
                            WriteLog "Removing $($package.FullName)"
                            Remove-Item -Path $package.FullName -Force
                        }
                        catch {
                            WriteLog "Failed to delete: $($package.FullName) - $_"
                            throw $_
                        }
                    }
                }
            }
            else {
                WriteLog "Single installer present; no pruning required."
            }
        }
    } # End foreach ($arch in $architecturesToDownload)
    
    return $overallResult
}
# Function to handle downloading a winget application in parallel
# This function is called by Invoke-ParallelProcessing for each app
function Start-WingetAppDownloadTask {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [PSCustomObject]$ApplicationItemData,
        [Parameter(Mandatory = $true)]
        [string]$AppListJsonPath,
        [Parameter(Mandatory = $true)]
        [string]$AppsPath,
        [Parameter()]
        [string]$UserAppListPath,
        [Parameter(Mandatory = $true)]
        [string]$OrchestrationPath,
        [Parameter(Mandatory = $true)]
        [System.Collections.Concurrent.ConcurrentQueue[hashtable]]$ProgressQueue,
        [string]$WindowsArch,
        [switch]$SkipWin32Json
    )
        
    $appName = $ApplicationItemData.Name
    $appId = $ApplicationItemData.Id
    $source = $ApplicationItemData.Source
	$installerArguments = if ($source -eq 'winget' -and $ApplicationItemData.PSObject.Properties['InstallerArguments']) {
		$ApplicationItemData.InstallerArguments
	}
    $status = "Checking..."
    $resultCode = -1
    $sanitizedAppName = ConvertTo-SafeName -Name $appName
    
    # Initial status update
    Invoke-ProgressUpdate -ProgressQueue $ProgressQueue -Identifier $appId -Status $status
    
    WriteLog "Starting download task for $($appName) with ID $($appId) from source $($source)."

    try {
        # Resolve the BYO app list path so duplicate checks honor custom file names.
        $userAppListPath = if (-not [string]::IsNullOrWhiteSpace($UserAppListPath)) { $UserAppListPath } else { Join-Path -Path $AppsPath -ChildPath "UserAppList.json" }
        $appFound = $false

        # 1. Check the configured BYO app list and content
        if (Test-Path -Path $userAppListPath) {
            try {
                $userAppListContent = Get-Content -Path $userAppListPath -Raw | ConvertFrom-Json
                $userAppEntry = $userAppListContent | Where-Object { $_.Name -eq $appName }

                if ($userAppEntry) {
                    $appFolder = Join-Path -Path "$AppsPath\Win32" -ChildPath $sanitizedAppName
                    if (Test-Path -Path $appFolder -PathType Container) {
                        $folderSize = (Get-ChildItem -Path $appFolder -Recurse | Measure-Object -Property Length -Sum -ErrorAction SilentlyContinue).Sum
                        if ($folderSize -gt 1MB) {
                            $appFound = $true
                            $status = "Not Downloaded: App in $userAppListPath and found in $appFolder"
                            Invoke-ProgressUpdate -ProgressQueue $ProgressQueue -Identifier $appId -Status $status
                            WriteLog "Found '$appName' in $userAppListPath and content exists in '$appFolder'."
                            return [PSCustomObject]@{ Id = $appId; Status = $status; ResultCode = 0 }
                        }
                        else {
                            $appFound = $true
                            $status = "App in '$userAppListPath' but content missing/small in '$appFolder'. Copy content or remove from UserAppList.json."
                            Invoke-ProgressUpdate -ProgressQueue $ProgressQueue -Identifier $appId -Status $status
                            WriteLog $status
                            return [PSCustomObject]@{ Id = $appId; Status = $status; ResultCode = 1 }
                        }
                    }
                    else {
                        $appFound = $true
                        $status = "App in '$userAppListPath' but content folder '$appFolder' not found. Copy content or remove from UserAppList.json."
                        Invoke-ProgressUpdate -ProgressQueue $ProgressQueue -Identifier $appId -Status $status
                        WriteLog $status
                        return [PSCustomObject]@{ Id = $appId; Status = $status; ResultCode = 1 }
                    }
                }
            }
            catch {
                WriteLog "Warning: Could not read or parse '$userAppListPath'. Error: $($_.Exception.Message)"
            }
        }

        # 2. Check existing downloaded Win32 content (folder-based)
        if (-not $appFound -and $source -eq 'winget') {
            $appFolder = Join-Path -Path "$AppsPath\Win32" -ChildPath $sanitizedAppName
            if (Test-Path -Path $appFolder -PathType Container) {
                $contentFound = $false
                if ($ApplicationItemData.Architecture -eq 'x86 x64') {
                    $x86Folder = Join-Path -Path $appFolder -ChildPath "x86"
                    $x64Folder = Join-Path -Path $appFolder -ChildPath "x64"
                    if ((Test-Path -Path $x86Folder -PathType Container) -and (Test-Path -Path $x64Folder -PathType Container)) {
                        $x86Size = (Get-ChildItem -Path $x86Folder -Recurse | Measure-Object -Property Length -Sum -ErrorAction SilentlyContinue).Sum
                        $x64Size = (Get-ChildItem -Path $x64Folder -Recurse | Measure-Object -Property Length -Sum -ErrorAction SilentlyContinue).Sum
                        if ($x86Size -gt 1MB -and $x64Size -gt 1MB) {
                            $contentFound = $true
                        }
                    }
                }
                else {
                    $folderSize = (Get-ChildItem -Path $appFolder -Recurse | Measure-Object -Property Length -Sum -ErrorAction SilentlyContinue).Sum
                    if ($folderSize -gt 1MB) {
                        $contentFound = $true
                    }
                }
                if ($contentFound) {
                    $appFound = $true
                    $status = "Not Downloaded: Existing content found in $appFolder"
                    Invoke-ProgressUpdate -ProgressQueue $ProgressQueue -Identifier $appId -Status $status
                    WriteLog "Found existing content for '$appName' in '$appFolder'. Skipping download to prevent duplicate entry."

                    # Regenerate WinGetWin32Apps.json for CLI builds when content already exists
                    # UI mode pre-downloads should not generate this file (SkipWin32Json)
                    if (-not $SkipWin32Json) {
                        $archFolders = Get-ChildItem -Path $appFolder -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -in @('x86', 'x64', 'arm64') }
                        if ($archFolders) {
                            foreach ($archFolder in $archFolders) {
                                # Add dependencies first (fail if dependencies cannot be processed)
                                $depResult = Add-Win32DependencySilentInstallCommands -ParentAppName $sanitizedAppName -ParentAppFolderPath $archFolder.FullName -OrchestrationPath $OrchestrationPath -SubFolder $archFolder.Name
                                if ($depResult -ne 0) {
                                    $status = "Error: Dependency manifests could not be processed for $sanitizedAppName ($($archFolder.Name))"
                                    WriteLog $status
                                    Invoke-ProgressUpdate -ProgressQueue $ProgressQueue -Identifier $appId -Status $status
                                    return [PSCustomObject]@{ Id = $appId; Status = $status; ResultCode = 5 }
                                }

                                WriteLog "Adding silent install command for pre-downloaded $sanitizedAppName ($($archFolder.Name)) to $OrchestrationPath\WinGetWin32Apps.json"
								$addResult = Add-Win32SilentInstallCommand -AppFolder $sanitizedAppName -AppFolderPath $archFolder.FullName -OrchestrationPath $OrchestrationPath -SubFolder $archFolder.Name -InstallerArguments $installerArguments -SkipRemoveOnFailure
                                if ($addResult -ne 0) {
                                    $status = "Error: Failed to generate silent install command for $sanitizedAppName ($($archFolder.Name))"
                                    WriteLog $status
                                    Invoke-ProgressUpdate -ProgressQueue $ProgressQueue -Identifier $appId -Status $status
                                    return [PSCustomObject]@{ Id = $appId; Status = $status; ResultCode = $addResult }
                                }
                            }
                        }
                        else {
                            # Add dependencies first (fail if dependencies cannot be processed)
                            $depResult = Add-Win32DependencySilentInstallCommands -ParentAppName $sanitizedAppName -ParentAppFolderPath $appFolder -OrchestrationPath $OrchestrationPath
                            if ($depResult -ne 0) {
                                $status = "Error: Dependency manifests could not be processed for $sanitizedAppName"
                                WriteLog $status
                                Invoke-ProgressUpdate -ProgressQueue $ProgressQueue -Identifier $appId -Status $status
                                return [PSCustomObject]@{ Id = $appId; Status = $status; ResultCode = 5 }
                            }

                            WriteLog "Adding silent install command for pre-downloaded $sanitizedAppName to $OrchestrationPath\WinGetWin32Apps.json"
							$addResult = Add-Win32SilentInstallCommand -AppFolder $sanitizedAppName -AppFolderPath $appFolder -OrchestrationPath $OrchestrationPath -InstallerArchitecture $ApplicationItemData.Architecture -InstallerArguments $installerArguments -SkipRemoveOnFailure
                            if ($addResult -ne 0) {
                                $status = "Error: Failed to generate silent install command for $sanitizedAppName"
                                WriteLog $status
                                Invoke-ProgressUpdate -ProgressQueue $ProgressQueue -Identifier $appId -Status $status
                                return [PSCustomObject]@{ Id = $appId; Status = $status; ResultCode = $addResult }
                            }
                        }
                    }
                    else {
                        WriteLog "Skipping WinGetWin32Apps.json regeneration for pre-downloaded $sanitizedAppName (UI mode)."
                    }

                    return [PSCustomObject]@{ Id = $appId; Status = $status; ResultCode = 0 }
                }
            }
        }

        # Check MSStore folder
        if (-not $appFound -and (Test-Path -Path "$AppsPath\MSStore" -PathType Container)) {
            $appFolder = Join-Path -Path "$AppsPath\MSStore" -ChildPath $sanitizedAppName
            if (Test-Path -Path $appFolder -PathType Container) {
                $folderSize = (Get-ChildItem -Path $appFolder -Recurse | Measure-Object -Property Length -Sum -ErrorAction SilentlyContinue).Sum
                if ($folderSize -gt 1MB) {
                    $appFound = $true
					if (-not $SkipWin32Json -and -not [string]::IsNullOrWhiteSpace($installerArguments)) {
						WriteLog "Arguments are not applied to '$appName': MSIX/AppX provisioning does not run a Win32 installer."
					}
                    $status = "Already downloaded (MSStore)"
                    Invoke-ProgressUpdate -ProgressQueue $ProgressQueue -Identifier $appId -Status $status
                    WriteLog "Found '$appName' content in '$appFolder'."
                    return [PSCustomObject]@{ Id = $appId; Status = $status; ResultCode = 0 }
                }
            }
        }

        # 3. If not found locally, add to AppList.json and download
        if (-not $appFound) {
            # Add to AppList.json with mutex lock for thread safety
            $appListContent = $null
            $appListDir = Split-Path -Path $AppListJsonPath -Parent
            if (-not (Test-Path -Path $appListDir -PathType Container)) {
                New-Item -Path $appListDir -ItemType Directory -Force | Out-Null
            }
            if (Test-Path -Path $AppListJsonPath) {
                try {
                    $appListContent = Get-Content -Path $AppListJsonPath -Raw | ConvertFrom-Json
                    if (-not $appListContent.PSObject.Properties['apps']) {
                        $appListContent = @{ apps = @() }
                    }
                }
                catch {
                    WriteLog "Warning: Could not read or parse '$AppListJsonPath'. Creating new structure. Error: $($_.Exception.Message)"
                    $appListContent = @{ apps = @() }
                }
            }
            else {
                $appListContent = @{ apps = @() }
            }

            $appExistsInAppList = $false
            if ($appListContent.apps) {
                foreach ($app in $appListContent.apps) {
                    if ($app.id -eq $appId) {
                        $appExistsInAppList = $true
                        break
                    }
                }
            }

            if (-not $appExistsInAppList) {
                $newApp = @{ name = $sanitizedAppName; id = $appId; source = $source }
                if (-not ($appListContent.apps -is [array])) { $appListContent.apps = @() }
                $appListContent.apps += $newApp
                try {
                    # Use a mutex lock to prevent race conditions when writing to the same file
                    $lockName = "AppListJsonLock"
                    $lock = New-Object System.Threading.Mutex($false, $lockName)
                    try {
                        $lock.WaitOne() | Out-Null
                        # Re-read content inside lock to ensure latest version
                        if (Test-Path -Path $AppListJsonPath) {
                            $currentAppListContent = Get-Content -Path $AppListJsonPath -Raw | ConvertFrom-Json
                            if (-not ($currentAppListContent.apps | Where-Object { $_.id -eq $appId })) {
                                $currentAppListContent.apps += $newApp
                                $currentAppListContent | ConvertTo-Json -Depth 10 | Set-Content -Path $AppListJsonPath -Encoding UTF8
                                WriteLog "Added '$appName' to '$AppListJsonPath'."
                            }
                            else {
                                WriteLog "'$appName' already exists in '$AppListJsonPath' (checked inside lock)."
                            }
                        }
                        else {
                            # File doesn't exist, write the initial content
                            $appListContent | ConvertTo-Json -Depth 10 | Set-Content -Path $AppListJsonPath -Encoding UTF8
                            WriteLog "Created '$AppListJsonPath' and added '$appName'."
                        }
                    }
                    finally {
                        $lock.ReleaseMutex()
                        $lock.Dispose()
                    }
                }
                catch {
                    WriteLog "Error saving '$AppListJsonPath'. Error: $($_.Exception.Message)"
                    $status = "Failed to save AppList.json: $($_.Exception.Message)"
                    Invoke-ProgressUpdate -ProgressQueue $ProgressQueue -Identifier $appId -Status $status
                    return [PSCustomObject]@{ Id = $appId; Status = $status; ResultCode = 1 }
                }
            }
            else {
                WriteLog "'$appName' already exists in '$AppListJsonPath'."
            }

            # Proceed with download
            $status = "Downloading..."
            Invoke-ProgressUpdate -ProgressQueue $ProgressQueue -Identifier $appId -Status $status

            # Ensure necessary folders exist
            WriteLog "Orchestration Path: $($OrchestrationPath)"
            if (-not (Test-Path -Path $OrchestrationPath -PathType Container)) {
                New-Item -Path $OrchestrationPath -ItemType Directory -Force | Out-Null
            }
            $win32Folder = Join-Path -Path $AppsPath -ChildPath "Win32"
            if ($source -eq "winget" -and -not (Test-Path -Path $win32Folder -PathType Container)) {
                New-Item -Path $win32Folder -ItemType Directory -Force | Out-Null
            }
            $storeAppsFolder = Join-Path -Path $AppsPath -ChildPath "MSStore"
            if ($source -eq "msstore" -and -not (Test-Path -Path $storeAppsFolder -PathType Container)) {
                New-Item -Path $storeAppsFolder -ItemType Directory -Force | Out-Null
            }

            try {
                # Call Get-Application to perform the actual download
                # Pass SkipWin32Json based on caller context (UI mode skips, CLI mode creates)
                $getAppParams = @{
                    AppName           = $appName
                    AppId             = $appId
                    Source            = $source
                    AppsPath          = $AppsPath
                    ApplicationArch   = $ApplicationItemData.Architecture
                    WindowsArch       = $WindowsArch
                    OrchestrationPath = $OrchestrationPath
					InstallerArguments = $installerArguments
                    ErrorAction       = 'Stop'
                }
                if ($SkipWin32Json) {
                    $getAppParams['SkipWin32Json'] = $true
                }
                $resultCode = Get-Application @getAppParams

                # Determine status based on result code
                switch ($resultCode) {
                    0 { $status = "Downloaded successfully" }
                    1 { $status = "Error: No app installers were found" }
                    2 { $status = "Silent install switch could not be found. Did not download." }
                    3 { $status = "Error: Publisher does not support download" }
                    4 { $status = "Skipped: Use 'msstore' source instead." }
                    5 { $status = "Error: Dependency manifest processing failed. Remove app or use BYO." }
                    6 { $status = "Error: Could not resolve installer from YAML. Remove app or use BYO." }
                    default { $status = "Downloaded with status: $resultCode" }
                }

                # Remove app from AppList.json if silent install switch could not be found (resultCode 2)
                if ($resultCode -eq 2) {
                    try {
                        if (Test-Path -Path $AppListJsonPath) {
                            $appListContent = Get-Content -Path $AppListJsonPath -Raw | ConvertFrom-Json
                            if ($appListContent.apps) {
                                $filteredApps = @($appListContent.apps | Where-Object { $_.id -ne $appId })
                                $appListContent.apps = $filteredApps
                                $appListContent | ConvertTo-Json -Depth 10 | Set-Content -Path $AppListJsonPath -Encoding UTF8
                                WriteLog "Removed '$appName' ($appId) from '$AppListJsonPath' due to missing silent install switch."
                            }
                        }
                    }
                    catch {
                        WriteLog "Failed to remove '$appName' from '$AppListJsonPath': $($_.Exception.Message)"
                    }
                }
            }
            catch {
                $status = $_.Exception.Message
                WriteLog "Download error for $($appName): $($_.Exception.Message)"
                $resultCode = 1
                Invoke-ProgressUpdate -ProgressQueue $ProgressQueue -Identifier $appId -Status $status
                
                # Remove app from AppList.json if publisher does not support download
                if ($_.Exception.Message -match "does not support downloads by the publisher") {
                    try {
                        if (Test-Path -Path $AppListJsonPath) {
                            $appListContent = Get-Content -Path $AppListJsonPath -Raw | ConvertFrom-Json
                            if ($appListContent.apps) {
                                $filteredApps = @($appListContent.apps | Where-Object { $_.id -ne $appId })
                                $appListContent.apps = $filteredApps
                                $appListContent | ConvertTo-Json -Depth 10 | Set-Content -Path $AppListJsonPath -Encoding UTF8
                                WriteLog "Removed '$appName' ($appId) from '$AppListJsonPath' due to publisher download restriction."
                            }
                        }
                    }
                    catch {
                        WriteLog "Failed to remove '$appName' from '$AppListJsonPath': $($_.Exception.Message)"
                    }
                }
            }
        }
    }
    catch {
        $status = $_.Exception.Message
        WriteLog "Unexpected error in Start-WingetAppDownloadTask for $($appName): $($_.Exception.Message)"
        $resultCode = 1
        Invoke-ProgressUpdate -ProgressQueue $ProgressQueue -Identifier $appId -Status $status
    }
    finally {
        # Ensure status is not empty before returning
        if ([string]::IsNullOrEmpty($status)) {
            $status = "Unknown failure"
            WriteLog "Status was empty for $appName ($appId), setting to default error."
            if ($resultCode -ne 0 -and $resultCode -ne 1 -and $resultCode -ne 2) {
                $resultCode = -1
            }
            Invoke-ProgressUpdate -ProgressQueue $ProgressQueue -Identifier $appId -Status $status
        }
        elseif ($resultCode -ne 0) {
            Invoke-ProgressUpdate -ProgressQueue $ProgressQueue -Identifier $appId -Status $status
        }
        else {
            Invoke-ProgressUpdate -ProgressQueue $ProgressQueue -Identifier $appId -Status $status
        }
    }
            
    # Return the final status and result code
    return @{ Id = $appId; Status = $status; ResultCode = $resultCode }
}

function Get-WinGetGeneratedInstallerArguments {
	param([pscustomobject]$App)

	if ($App.source -eq 'winget' -and $App.PSObject.Properties['Arguments'] -and $App.Arguments -is [string] -and
		(-not $App.PSObject.Properties['CommandLine'] -or [string]::IsNullOrWhiteSpace($App.CommandLine)) -and
		-not [string]::IsNullOrWhiteSpace($App.Arguments)) {
		return $App.Arguments
	}
}

function Get-Apps {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory = $true)]
        [string]$AppList,
        [Parameter(Mandatory = $true)]
        [string]$AppsPath,
        [Parameter()]
        [string]$UserAppListPath,
        [Parameter(Mandatory = $true)]
        [string]$WindowsArch,
        [Parameter(Mandatory = $true)]
        [string]$OrchestrationPath,
        [Parameter(Mandatory = $false)]
        [string]$LogFilePath,
        [Parameter(Mandatory = $false)]
        [int]$ThrottleLimit = 5
    )
    
    # Load and validate app list
    $apps = Get-Content -Path $AppList -Raw | ConvertFrom-Json
    if (-not $apps -or -not $apps.apps -or $apps.apps.Count -eq 0) {
        WriteLog "No apps were specified in AppList.json file."
        return
    }
    
    # Log app list summary
    $wingetApps = $apps.apps | Where-Object { $_.source -eq "winget" }
    if ($wingetApps) {
        WriteLog 'Winget apps to be installed:'
        $wingetApps | ForEach-Object { WriteLog $_.Name }
    }
    
    $storeApps = $apps.apps | Where-Object { $_.source -eq "msstore" }
    if ($storeApps) {
        WriteLog 'Store apps to be installed:'
        $storeApps | ForEach-Object { WriteLog $_.Name }
    }
    
    # Ensure WinGet is available
    $wingetStatus = Confirm-WinGetInstallation -WindowsArch $WindowsArch -PassThru
    
    # Create necessary folders
    $win32Folder = Join-Path -Path $AppsPath -ChildPath "Win32"
    $storeAppsFolder = Join-Path -Path $AppsPath -ChildPath "MSStore"
    
    if (-not (Test-Path -Path $win32Folder -PathType Container)) {
        WriteLog "Creating folder for Winget Win32 apps: $win32Folder"
        New-Item -Path $win32Folder -ItemType Directory -Force | Out-Null
    }
    if (-not (Test-Path -Path $storeAppsFolder -PathType Container)) {
        WriteLog "Creating folder for MSStore apps: $storeAppsFolder"
        New-Item -Path $storeAppsFolder -ItemType Directory -Force | Out-Null
    }
    
    # Transform apps into the format expected by Invoke-ParallelProcessing
    $itemsToProcess = $apps.apps | ForEach-Object {
        $appArch = if ($_.PSObject.Properties['architecture']) { $_.architecture } else { $WindowsArch }
        [PSCustomObject]@{
			Name               = $_.name
			Id                 = $_.id
			Source             = $_.source
			Architecture       = $appArch
			InstallerArguments = Get-WinGetGeneratedInstallerArguments -App $_
        }
    }
    
    WriteLog "Starting parallel download of $($itemsToProcess.Count) applications with ThrottleLimit: $ThrottleLimit"
    
    # Build task arguments for Invoke-ParallelProcessing
    # CLI builds should create WinGetWin32Apps.json, so SkipWin32Json is false
    $taskArguments = @{
        AppsPath          = $AppsPath
        UserAppListPath   = $UserAppListPath
        AppListJsonPath   = $AppList
        OrchestrationPath = $OrchestrationPath
        WindowsArch       = $WindowsArch
        SkipWin32Json     = $false
        WingetModulePath  = $wingetStatus.ModulePath
        WingetModuleVersion = $wingetStatus.ModuleVersion
    }
    
    # Invoke parallel processing in non-UI mode (no WindowObject or ListViewControl)
    $parallelResults = Invoke-ParallelProcessing -ItemsToProcess $itemsToProcess `
        -IdentifierProperty 'Id' `
        -StatusProperty 'DownloadStatus' `
        -TaskType 'WingetDownload' `
        -TaskArguments $taskArguments `
        -CompletedStatusText "Completed" `
        -ErrorStatusPrefix "Error: " `
        -MainThreadLogPath $LogFilePath `
        -ThrottleLimit $ThrottleLimit
    
    WriteLog "Parallel download of applications completed."
    
	# Apply raw overrides not handled during command generation, along with exit-code settings.
    try {
        $overrideMap = @{}
        foreach ($app in $apps.apps) {
            if ($app.source -in @('winget', 'msstore')) {
                $hasCmd = ($app.PSObject.Properties['CommandLine'] -and -not [string]::IsNullOrWhiteSpace($app.CommandLine))
				$hasArgs = ($app.PSObject.Properties['Arguments'] -and -not [string]::IsNullOrWhiteSpace($app.Arguments) -and
					-not (Get-WinGetGeneratedInstallerArguments -App $app))
                $hasAdd = ($app.PSObject.Properties['AdditionalExitCodes'] -and -not [string]::IsNullOrWhiteSpace($app.AdditionalExitCodes))
                $hasIgnore = ($app.PSObject.Properties['IgnoreNonZeroExitCodes'])
                if ($hasCmd -or $hasArgs -or $hasAdd -or $hasIgnore) {
                    $overrideMap[$app.name] = @{
                        CommandLine            = if ($hasCmd) { $app.CommandLine } else { $null }
                        Arguments              = if ($hasArgs) { $app.Arguments } else { $null }
                        AdditionalExitCodes    = if ($hasAdd) { $app.AdditionalExitCodes } else { $null }
                        IgnoreNonZeroExitCodes = if ($hasIgnore) { [bool]$app.IgnoreNonZeroExitCodes } else { $null }
                    }
                }
            }
        }
    
        if ($overrideMap.Count -gt 0) {
            $winGetWin32Path = Join-Path -Path $OrchestrationPath -ChildPath 'WinGetWin32Apps.json'
            if (Test-Path -Path $winGetWin32Path) {
                # Lock WinGetWin32Apps.json during override writes to avoid any unexpected concurrent access
                $mutexName = Get-WinGetWin32AppsJsonMutexName -WinGetWin32AppsJsonPath $winGetWin32Path
                Invoke-WithNamedMutex -MutexName $mutexName -TimeoutSeconds 60 -ScriptBlock {
                    [array]$appsDataUpdated = Get-Content -Path $winGetWin32Path -Raw | ConvertFrom-Json
                    $changed = $false
                    foreach ($entry in $appsDataUpdated) {
                        if ($overrideMap.ContainsKey($entry.Name)) {
                            $ov = $overrideMap[$entry.Name]
                            if ($ov.CommandLine) {
                                WriteLog "Override (AppList.json) CommandLine for $($entry.Name)"
                                $entry.CommandLine = $ov.CommandLine
                                $changed = $true
                            }
                            if ($ov.Arguments) {
                                WriteLog "Override (AppList.json) Arguments for $($entry.Name)"
                                $entry.Arguments = $ov.Arguments
                                $changed = $true
                            }
                            if ($ov.ContainsKey('AdditionalExitCodes') -and $null -ne $ov.AdditionalExitCodes) {
                                WriteLog "Override (AppList.json) AdditionalExitCodes for $($entry.Name)"
                                $entry | Add-Member -NotePropertyName AdditionalExitCodes -NotePropertyValue $ov.AdditionalExitCodes -Force
                                $changed = $true
                            }
                            if ($ov.ContainsKey('IgnoreNonZeroExitCodes') -and $null -ne $ov.IgnoreNonZeroExitCodes) {
                                WriteLog "Override (AppList.json) IgnoreNonZeroExitCodes for $($entry.Name)"
                                $entry | Add-Member -NotePropertyName IgnoreNonZeroExitCodes -NotePropertyValue ([bool]$ov.IgnoreNonZeroExitCodes) -Force
                                $changed = $true
                            }
                        }
                    }
                    if ($changed) {
                        $jsonText = $appsDataUpdated | ConvertTo-Json -Depth 10
                        Set-FileContentAtomic -Path $winGetWin32Path -Content $jsonText
                        WriteLog "Applied AppList.json command overrides to WinGetWin32Apps.json"
                    }
                    else {
                        WriteLog "No matching apps required command overrides."
                    }
                }
            }
            else {
                WriteLog "WinGetWin32Apps.json not found; no overrides applied."
            }
        }
    }
    catch {
        WriteLog "Failed to apply AppList.json command overrides: $($_.Exception.Message)"
    }
    
    # Post-processing: Ensure WinGetWin32Apps.json ordering matches AppList.json
    # Parallel downloads can append entries in completion order. We reorder and re-prioritize
    # so install order matches the ordering specified in AppList.json.
    try {
        $winGetWin32Path = Join-Path -Path $OrchestrationPath -ChildPath 'WinGetWin32Apps.json'
        if (Test-Path -Path $winGetWin32Path) {
            # Build desired order map from AppList.json (winget entries only)
            $desiredOrderMap = @{}
            $orderIndex = 0
            foreach ($app in ($apps.apps | Where-Object { $_.source -eq 'winget' })) {
                if (-not [string]::IsNullOrWhiteSpace($app.name) -and -not $desiredOrderMap.ContainsKey($app.name)) {
                    $desiredOrderMap[$app.name] = $orderIndex
                    $orderIndex++
                }
            }
    
            # Only attempt reordering when we have a meaningful order map
            if ($desiredOrderMap.Count -gt 0) {
                # Lock WinGetWin32Apps.json to serialize reads/writes
                $mutexName = Get-WinGetWin32AppsJsonMutexName -WinGetWin32AppsJsonPath $winGetWin32Path
                Invoke-WithNamedMutex -MutexName $mutexName -TimeoutSeconds 60 -ScriptBlock {
                    # Load existing WinGetWin32Apps.json content
                    [array]$currentAppsData = Get-Content -Path $winGetWin32Path -Raw | ConvertFrom-Json
                    if ($null -eq $currentAppsData) {
                        $currentAppsData = @()
                    }
    
                    # Only reorder when there is more than one entry
                    if ($currentAppsData.Count -gt 1) {
                        # Capture original order for change detection
                        $originalNames = @($currentAppsData | ForEach-Object { $_.Name })
    
                        # Build sortable records that preserve stable ordering for ties
                        $indexed = @()
                        for ($i = 0; $i -lt $currentAppsData.Count; $i++) {
                            $entry = $currentAppsData[$i]
    
                            # If this is a dependency entry, order it with (and before) its parent app
                            $dependencyFor = $null
                            if ($entry.PSObject.Properties['DependencyFor']) {
                                $dependencyFor = $entry.DependencyFor
                            }
    
                            # Normalize entry names like "Foo (x64)" back to "Foo" for ordering
                            $baseName = $entry.Name
                            if (-not [string]::IsNullOrWhiteSpace($dependencyFor)) {
                                $baseName = $dependencyFor
                            }
                            if (-not [string]::IsNullOrWhiteSpace($baseName)) {
                                $baseName = ($baseName -replace '\s+\((x86|x64|arm64)\)$', '')
                            }
    
                            # Determine desired order; unknown entries are pushed to the end
                            $orderKey = [int]::MaxValue
                            if (-not [string]::IsNullOrWhiteSpace($baseName) -and $desiredOrderMap.ContainsKey($baseName)) {
                                $orderKey = [int]$desiredOrderMap[$baseName]
                            }
    
                            # Dependencies must install before the parent app within the same OrderKey
                            $isDependency = 1
                            if (-not [string]::IsNullOrWhiteSpace($dependencyFor)) {
                                $isDependency = 0
                            }
    
                            $indexed += [PSCustomObject]@{
                                OrderKey      = $orderKey
                                IsDependency  = $isDependency
                                OriginalIndex = $i
                                App           = $entry
                            }
                        }
    
                        # Sort by desired AppList.json order, dependencies first, stable within same group using OriginalIndex
                        $sorted = $indexed | Sort-Object -Property OrderKey, IsDependency, OriginalIndex
                        $reorderedApps = @($sorted | ForEach-Object { $_.App })
    
                        # Detect whether priority needs to be rewritten (even if order is unchanged)
                        $priorityNeedsUpdate = $false
                        for ($p = 0; $p -lt $reorderedApps.Count; $p++) {
                            if ($reorderedApps[$p].PSObject.Properties['Priority'] -and $reorderedApps[$p].Priority -eq ($p + 1)) {
                                continue
                            }
                            $priorityNeedsUpdate = $true
                            break
                        }
    
                        # Detect whether the array order actually changed
                        $sortedNames = @($reorderedApps | ForEach-Object { $_.Name })
                        $orderNeedsUpdate = (($originalNames -join "`n") -ne ($sortedNames -join "`n"))
    
                        if ($orderNeedsUpdate -or $priorityNeedsUpdate) {
                            # Re-assign priority sequentially to match the ordering
                            for ($p = 0; $p -lt $reorderedApps.Count; $p++) {
                                $reorderedApps[$p].Priority = $p + 1
                            }
    
                            # Write updated JSON content atomically
                            $jsonText = $reorderedApps | ConvertTo-Json -Depth 10
                            Set-FileContentAtomic -Path $winGetWin32Path -Content $jsonText
                            WriteLog "Reordered and re-prioritized WinGetWin32Apps.json to match AppList.json ordering."
                        }
                        else {
                            WriteLog "WinGetWin32Apps.json is already ordered to match AppList.json; no reorder needed."
                        }
                    }
                }
            }
        }
    }
    catch {
        WriteLog "Failed to reorder WinGetWin32Apps.json: $($_.Exception.Message)"
    }
}
function Install-WinGet {
	[CmdletBinding()]
	param (
		[string]$Architecture,
		[version]$Version
	)

	# Repair selects the host architecture, not the image's WindowsArch.
	WriteLog "Installing WinGet on the build host (image architecture: $Architecture)."
	$repairParameters = @{ ErrorAction = 'Stop' }
	if ($null -ne $Version) {
		$repairParameters.Version = if ($Version.Revision -gt 0) { $Version.ToString() } else { $Version.ToString(3) }
	}
	else {
		$repairParameters.Latest = $true
	}

	try {
		$currentStatus = Get-WinGetComponentStatus
		if ($currentStatus.WinGetStatus -eq 'Unable to check') {
			throw $currentStatus.ErrorMessage
		}
		if ($null -ne $Version -and $currentStatus.WinGetInstalled -and $currentStatus.WinGetVersionObject -ge $Version) {
			WriteLog "WinGet CLI $($currentStatus.WinGetVersion) already meets the requested version $Version. No update is needed."
			return
		}
		$resultCodes = @(Microsoft.WinGet.Client\Repair-WinGetPackageManager @repairParameters)
		foreach ($resultCode in $resultCodes) {
			if ($resultCode -isnot [int] -or $resultCode -ne 0) {
				throw "WinGet repair returned an unsuccessful result: $resultCode"
			}
		}

		$status = Get-WinGetComponentStatus
		$requiredVersion = if ($null -ne $Version) { $Version } else { $status.RequiredWinGetVersion }
		if (-not $status.WinGetInstalled -or $status.WinGetVersionObject -lt $requiredVersion) {
			throw "WinGet CLI update is incomplete. Detected: $($status.WinGetVersion). Required: $requiredVersion. $($status.ErrorMessage)"
		}
		WriteLog "WinGet CLI installation verified: $($status.WinGetVersion)."
	}
	catch {
		WriteLog "WinGet CLI installation failed: $($_.Exception.Message)"
		throw
	}
}

function Get-WinGetRequiredModuleVersion {
	[CmdletBinding()]
	param(
		[version]$WinGetVersion,
		[ValidateNotNull()]
		[version]$MinimumVersion = [version]'1.8.1911'
	)

	$requiredModuleVersion = [version]::new($MinimumVersion.Major, $MinimumVersion.Minor, [Math]::Max(0, $MinimumVersion.Build), [Math]::Max(0, $MinimumVersion.Revision))
	# The elevated activation transport changed on both sides in 1.29.380.
	$activationMinimum = [version]'1.29.380'
	if ($null -ne $WinGetVersion -and $WinGetVersion -ge $activationMinimum -and $requiredModuleVersion -lt $activationMinimum) {
		$requiredModuleVersion = [version]::new($activationMinimum.Major, $activationMinimum.Minor, $activationMinimum.Build, 0)
	}
	return $requiredModuleVersion
}

function Get-WinGetComponentStatus {
	[CmdletBinding()]
	param(
		[ValidateNotNull()]
		[version]$MinimumVersion = [version]'1.8.1911'
	)

	$minimumVersion = [version]::new($MinimumVersion.Major, $MinimumVersion.Minor, [Math]::Max(0, $MinimumVersion.Build), [Math]::Max(0, $MinimumVersion.Revision))
	$moduleName = 'Microsoft.WinGet.Client'
	$status = [PSCustomObject]@{
		Success               = $false
		NeedsUpdate           = $true
		WinGetInstalled       = $false
		WinGetNeedsUpdate     = $true
		WinGetVersion         = 'Not installed'
		WinGetVersionObject   = $null
		WinGetPath            = $null
		WinGetStatus          = 'Not checked'
		RequiredWinGetVersion = $minimumVersion
		RequiredModuleVersion = $minimumVersion
		ModuleInstalled       = $false
		ModuleNeedsUpdate     = $true
		ModuleVersion         = 'Not installed'
		ModuleVersionObject   = $null
		ModulePath            = $null
		ModuleLoaded          = $false
		LoadedModuleVersion   = 'Not loaded'
		RestartRequired       = $false
		CmdletAvailable       = $false
		ErrorMessage          = ''
	}

	try {
		$issues = [System.Collections.Generic.List[string]]::new()
		$wingetModule = Get-Module -ListAvailable -Name $moduleName -ErrorAction Stop | Sort-Object Version -Descending | Select-Object -First 1
		$loadedModules = @(Get-Module -Name $moduleName -All)
		$loadedAssemblies = @([AppDomain]::CurrentDomain.GetAssemblies() | Where-Object {
			-not $_.IsDynamic -and $_.GetName().Name -in @('Microsoft.WinGet.Client.Engine', 'Microsoft.WinGet.Client.Cmdlets')
		})
		$status.ModuleLoaded = $loadedModules.Count -gt 0 -or $loadedAssemblies.Count -gt 0
		if ($loadedModules.Count -gt 0) {
			$status.LoadedModuleVersion = ($loadedModules | ForEach-Object { $_.Version.ToString() } | Sort-Object -Unique) -join ', '
		}

		if ($null -ne $wingetModule) {
			$moduleVersion = [version]$wingetModule.Version
			$status.ModuleInstalled = $true
			$status.ModuleVersion = $moduleVersion.ToString()
			$status.ModuleVersionObject = [version]::new($moduleVersion.Major, $moduleVersion.Minor, [Math]::Max(0, $moduleVersion.Build), [Math]::Max(0, $moduleVersion.Revision))
			$status.ModulePath = $wingetModule.Path
			$status.ModuleNeedsUpdate = $status.ModuleVersionObject -lt $minimumVersion
			if ($status.ModuleVersionObject -gt $status.RequiredWinGetVersion) {
				$status.RequiredWinGetVersion = $status.ModuleVersionObject
			}
			foreach ($loadedModule in $loadedModules) {
				$loadedVersion = $loadedModule.Version
				$loadedVersion = [version]::new($loadedVersion.Major, $loadedVersion.Minor, [Math]::Max(0, $loadedVersion.Build), [Math]::Max(0, $loadedVersion.Revision))
				if ($loadedVersion -ne $status.ModuleVersionObject) {
					$status.RestartRequired = $true
				}
			}
			$moduleDirectory = [IO.Path]::GetDirectoryName($status.ModulePath) + '\'
			foreach ($assembly in $loadedAssemblies) {
				if (-not $assembly.Location.StartsWith($moduleDirectory, [StringComparison]::OrdinalIgnoreCase)) {
					$status.RestartRequired = $true
					WriteLog "WinGet native components are already loaded from $($assembly.Location)."
				}
			}
			WriteLog "Microsoft.WinGet.Client selected: $($status.ModuleVersion), path: $($status.ModulePath), loaded: $($status.LoadedModuleVersion)."
		}
		else {
			$issues.Add('Microsoft.WinGet.Client is not installed.')
		}

		# Probe the CLI without activating the module's COM server.
		$wingetCommand = Get-Command -Name winget.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
		if ($null -ne $wingetCommand) {
			$status.WinGetPath = $wingetCommand.Source
		}
		else {
			$appInstaller = Get-AppxPackage -Name Microsoft.DesktopAppInstaller -ErrorAction Stop | Sort-Object Version -Descending | Select-Object -First 1
			if ($null -ne $appInstaller -and -not [string]::IsNullOrWhiteSpace($appInstaller.InstallLocation)) {
				$wingetPath = Join-Path $appInstaller.InstallLocation 'winget.exe'
				if (Test-Path -LiteralPath $wingetPath -PathType Leaf) {
					$status.WinGetPath = $wingetPath
				}
			}
		}
		if ($null -ne $status.WinGetPath) {
			$versionOutput = & $status.WinGetPath --version 2>&1
			$versionText = ($versionOutput | Out-String).Trim()
			if ($LASTEXITCODE -ne 0) {
				throw "WinGet CLI version check failed with exit code ${LASTEXITCODE}: $versionText"
			}
			if ($versionText -notmatch '^[vV]?(\d+\.\d+\.\d+(?:\.\d+)?)(?:-[0-9A-Za-z.-]+)?$') {
				throw "Could not parse WinGet CLI version: $versionText"
			}
			$cliVersion = [version]$matches[1]
			$status.WinGetInstalled = $true
			$status.WinGetVersion = $cliVersion.ToString()
			$status.WinGetVersionObject = [version]::new($cliVersion.Major, $cliVersion.Minor, $cliVersion.Build, [Math]::Max(0, $cliVersion.Revision))
			$status.WinGetNeedsUpdate = $status.WinGetVersionObject -lt $status.RequiredWinGetVersion
			if ($status.WinGetNeedsUpdate) {
				$issues.Add("WinGet CLI $($status.WinGetVersion) must be $($status.RequiredWinGetVersion) or later for module $($status.ModuleVersion).")
			}
			WriteLog "WinGet CLI detected: $($status.WinGetVersion); required: $($status.RequiredWinGetVersion)."
		}
		else {
			$issues.Add("WinGet CLI is not installed for the current user. Required version: $($status.RequiredWinGetVersion).")
		}
		$status.RequiredModuleVersion = Get-WinGetRequiredModuleVersion -WinGetVersion $status.WinGetVersionObject -MinimumVersion $minimumVersion
		if ($status.ModuleInstalled) {
			$status.ModuleNeedsUpdate = $status.ModuleVersionObject -lt $status.RequiredModuleVersion
			if ($status.ModuleNeedsUpdate) {
				if ($status.RequiredModuleVersion -gt $minimumVersion) {
					$issues.Add("Microsoft.WinGet.Client $($status.ModuleVersion) must be $($status.RequiredModuleVersion) or later for WinGet CLI $($status.WinGetVersion). Update the module before using WinGet.")
				}
				else {
					$issues.Add("Microsoft.WinGet.Client $($status.ModuleVersion) is below the minimum $MinimumVersion.")
				}
			}
		}
		if ($status.RestartRequired) {
			$issues.Add('A different WinGet module version is already loaded. Save your work and restart FFU/PowerShell before using WinGet.')
		}
		$status.NeedsUpdate = $status.ModuleNeedsUpdate -or $status.WinGetNeedsUpdate
		$status.Success = $issues.Count -eq 0
		$status.ErrorMessage = $issues -join ' '
		$status.WinGetStatus = if ($status.Success) { 'Compatible' } elseif ($status.RestartRequired) { 'Restart required' } else { 'Update required' }
		if (-not $status.Success) {
			WriteLog "WinGet prerequisites: $($status.ErrorMessage)"
		}
	}
	catch {
		$status.ErrorMessage = "Unable to check WinGet components: $($_.Exception.Message)"
		$status.WinGetStatus = 'Unable to check'
		WriteLog $status.ErrorMessage
	}
	return $status
}

function Get-WinGetAvailableUpdates {
	[CmdletBinding()]
	param()

	$updates = [PSCustomObject]@{
		WinGetVersion       = 'Unable to check'
		WinGetVersionObject = $null
		ModuleVersion       = 'Unable to check'
		ModuleVersionObject = $null
		WinGetError         = ''
		ModuleError         = ''
	}
	try {
		$release = Invoke-RestMethod -Uri 'https://api.github.com/repos/microsoft/winget-cli/releases/latest' -Headers @{
			'User-Agent' = 'FFUBuilderUI'
			'Accept' = 'application/vnd.github+json'
		} -TimeoutSec 5 -ErrorAction Stop
		if ($release.prerelease -or $release.tag_name -notmatch '^[vV]?(\d+\.\d+\.\d+(?:\.\d+)?)$') {
			throw "Unexpected stable WinGet release version: $($release.tag_name)"
		}
		$version = [version]$matches[1]
		$updates.WinGetVersion = $version.ToString()
		$updates.WinGetVersionObject = [version]::new($version.Major, $version.Minor, $version.Build, [Math]::Max(0, $version.Revision))
		WriteLog "Latest stable WinGet CLI: $($updates.WinGetVersion)."
	}
	catch {
		$updates.WinGetError = $_.Exception.Message
		WriteLog "Unable to check WinGet CLI updates: $($updates.WinGetError)"
	}
	try {
		# Avoid PowerShellGet prompting to bootstrap a provider during a read-only check.
		$null = Get-PackageProvider -Name NuGet -ListAvailable -ErrorAction Stop
		$module = Find-Module -Name Microsoft.WinGet.Client -Repository PSGallery -ErrorAction Stop
		$version = [version]$module.Version
		if ($null -eq $version) {
			throw 'PSGallery did not return a Microsoft.WinGet.Client version.'
		}
		$updates.ModuleVersion = $version.ToString()
		$updates.ModuleVersionObject = [version]::new($version.Major, $version.Minor, [Math]::Max(0, $version.Build), [Math]::Max(0, $version.Revision))
		WriteLog "Latest stable Microsoft.WinGet.Client: $($updates.ModuleVersion)."
	}
	catch {
		$updates.ModuleError = $_.Exception.Message
		WriteLog "Unable to check WinGet module updates: $($updates.ModuleError)"
	}
	return $updates
}

function Confirm-WinGetInstallation {
	[CmdletBinding()]
	param(
		[Parameter(Mandatory = $true)]
		[string]$WindowsArch,
		[switch]$PassThru
	)

	WriteLog "Checking WinGet prerequisites for $WindowsArch application downloads."
	$status = Get-WinGetComponentStatus
	if (-not $status.Success) {
		$message = "WinGet prerequisites failed. CLI: $($status.WinGetVersion). Module: $($status.ModuleVersion). Required CLI: $($status.RequiredWinGetVersion). Required module: $($status.RequiredModuleVersion). $($status.ErrorMessage) Use Check Winget Status in FFU Builder to select updates, or update the components manually and restart PowerShell. This operation does not install or update WinGet."
		WriteLog $message
		throw $message
	}
	try {
		$module = Import-Module -Name $status.ModulePath -Global -PassThru -ErrorAction Stop
		$loadedVersion = $module.Version
		$loadedVersion = [version]::new($loadedVersion.Major, $loadedVersion.Minor, [Math]::Max(0, $loadedVersion.Build), [Math]::Max(0, $loadedVersion.Revision))
		if ($loadedVersion -ne $status.ModuleVersionObject) {
			throw 'The loaded WinGet module differs from the validated version. Restart FFU/PowerShell.'
		}
		$null = Get-Command -Name Find-WinGetPackage, Export-WinGetPackage -Module Microsoft.WinGet.Client -ErrorAction Stop
		$status.CmdletAvailable = $true
		$status.ModuleLoaded = $true
		$status.LoadedModuleVersion = $module.Version.ToString()
	}
	catch {
		WriteLog "Unable to load the validated WinGet module: $($_.Exception.Message)"
		throw
	}
	if ($PassThru) {
		return $status
	}
}
# --------------------------------------------------------------------------
# SECTION: WinGetWin32Apps.json File Locking Helpers
# --------------------------------------------------------------------------
function Get-WinGetWin32AppsJsonMutexName {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$WinGetWin32AppsJsonPath
    )

    # Create a stable, safe mutex name based on the full file path
    # This prevents cross-runspace/cross-process corruption when multiple apps write the same JSON.
    $normalizedPath = $WinGetWin32AppsJsonPath.ToLowerInvariant()
    $sha256 = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($normalizedPath)
        $hashBytes = $sha256.ComputeHash($bytes)
    }
    finally {
        $sha256.Dispose()
    }

    $hash = -join ($hashBytes | ForEach-Object { $_.ToString('x2') })
    return "WinGetWin32AppsJsonLock_$hash"
}

function Invoke-WithNamedMutex {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$MutexName,
        [Parameter(Mandatory = $true)]
        [scriptblock]$ScriptBlock,
        [int]$TimeoutSeconds = 60
    )

    # Use a named mutex so all parallel runspaces serialize file access
    $mutex = New-Object System.Threading.Mutex($false, $MutexName)
    $lockTaken = $false

    try {
        $lockTaken = $mutex.WaitOne([TimeSpan]::FromSeconds($TimeoutSeconds))
        if (-not $lockTaken) {
            throw "Timed out waiting for mutex '$MutexName' after $TimeoutSeconds seconds."
        }

        & $ScriptBlock
    }
    finally {
        if ($lockTaken) {
            try {
                $mutex.ReleaseMutex() | Out-Null
            }
            catch {
                # Best-effort release; ignore release failures
            }
        }
        $mutex.Dispose()
    }
}

function Set-FileContentAtomic {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,
        [Parameter(Mandatory = $true)]
        [string]$Content
    )

    # Write to a unique temp file in the same directory and then rename into place
    # to reduce the chance of partial writes.
    $parentPath = Split-Path -Path $Path -Parent
    if (-not (Test-Path -Path $parentPath -PathType Container)) {
        New-Item -Path $parentPath -ItemType Directory -Force | Out-Null
    }

    $tempPath = "$Path.$([guid]::NewGuid().ToString('N')).tmp"
    Set-Content -Path $tempPath -Value $Content -Encoding UTF8

    try {
        # PowerShell 7+ (.NET) supports overwrite via File.Move overload
        [System.IO.File]::Move($tempPath, $Path, $true)
    }
    catch {
        # Fallback for environments where overwrite overload is unavailable
        Move-Item -Path $tempPath -Destination $Path -Force
    }
}
    
function Get-WinGetYamlScalarValue {
	[CmdletBinding()]
	param(
		[string]$YamlText,
		[Parameter(Mandatory = $true)]
		[string]$Key,
		[switch]$RootOnly
	)

	$indent = if ($RootOnly) { '' } else { '[ \t]*' }
	$scalar = [regex]::Match($YamlText, "(?im)^$indent$([regex]::Escape($Key))[ \t]*:(?<value>[^\r\n]*)")
	if (-not $scalar.Success) { return $null }

	$value = $scalar.Groups['value'].Value.Trim()
	if ($value.Length -ge 2) {
		if ($value.StartsWith("'") -and $value.EndsWith("'")) {
			return $value.Substring(1, $value.Length - 2).Replace("''", "'")
		}
		if ($value.StartsWith('"') -and $value.EndsWith('"')) {
			return $value.Substring(1, $value.Length - 2) -replace '\\([\\"])', '$1'
		}
	}
	return $value
}

function Get-WinGetYamlSection {
	param([string]$YamlText, [string]$Key)

	# WinGet emits block mappings and sequences; sequence entries may have no additional indent.
	$section = [regex]::Match($YamlText, "(?ims)^${Key}[ \t]*:[^\r\n]*(?:\r?\n|\z)(?<body>.*?)(?=^[^ \t\r\n#-]|\z)")
	if ($section.Success) { return $section.Groups['body'].Value }
}

function Get-WinGetYamlSequenceItem {
	param([string]$YamlText)

	$pattern = '(?ms)^(?<prefix>(?<indent> *)- +)(?<body>.*?)(?=^\k<indent>- +|\z)'
	foreach ($item in [regex]::Matches($YamlText, $pattern)) {
		$indent = $item.Groups['prefix'].Length
		$item.Groups['body'].Value -replace "(?m)^ {$indent}", ''
	}
}

function Get-WinGetNestedInstaller {
	param(
		[string]$YamlText,
		[string]$Architecture,
		[string]$AppFolderPath
	)

	if ($YamlText -notmatch '(?im)^[ \t]*NestedInstallerFiles[ \t]*:') { return }

	$packageFiles = Get-WinGetYamlSection -YamlText $YamlText -Key 'NestedInstallerFiles'
	$installerSection = Get-WinGetYamlSection -YamlText $YamlText -Key 'Installers'
	$installers = @(foreach ($installerYaml in (Get-WinGetYamlSequenceItem -YamlText $installerSection)) {
		[pscustomobject]@{
			YamlText     = $installerYaml
			Architecture = Get-WinGetYamlScalarValue -YamlText $installerYaml -Key 'Architecture' -RootOnly
			NestedFiles  = Get-WinGetYamlSection -YamlText $installerYaml -Key 'NestedInstallerFiles'
		}
	})
	if ($null -eq $packageFiles -and -not ($installers | Where-Object { $null -ne $_.NestedFiles })) { return }

	$selectedInstaller = $null
	if ($installers.Count -eq 1) {
		# WinGet exports the installer it selected, including after an architecture fallback.
		$selectedInstaller = $installers[0]
	}
	elseif ($installers.Count -gt 1) {
		$matchingInstallers = @($installers | Where-Object { $_.Architecture -eq $Architecture })
		if ($matchingInstallers.Count -ne 1) {
			throw [IO.InvalidDataException]::new("Could not select one installer block for architecture '$Architecture'.")
		}
		$selectedInstaller = $matchingInstallers[0]
	}

	$selectedYaml = if ($null -ne $selectedInstaller) { $selectedInstaller.YamlText } else { '' }
	$nestedFiles = $packageFiles
	if ($null -ne $selectedInstaller -and $null -ne $selectedInstaller.NestedFiles) {
		$nestedFiles = $selectedInstaller.NestedFiles
	}

	$relativePath = $null
	if ($null -ne $nestedFiles) {
		$fileEntries = @(Get-WinGetYamlSequenceItem -YamlText $nestedFiles)
		if ($fileEntries.Count -ne 1) {
			throw [IO.InvalidDataException]::new('NestedInstallerFiles must declare exactly one installer.')
		}

		$relativePath = Get-WinGetYamlScalarValue -YamlText $fileEntries[0] -Key 'RelativeFilePath' -RootOnly
		if ([string]::IsNullOrWhiteSpace($relativePath) -or [IO.Path]::IsPathRooted($relativePath) -or
			$relativePath -match '(^|[\\/])\.\.([\\/]|$)|[<>:"|?*\x00-\x1f]') {
			throw [IO.InvalidDataException]::new("Nested installer path must be relative to the app folder: '$relativePath'.")
		}

		$nestedType = Get-WinGetYamlScalarValue -YamlText $selectedYaml -Key 'NestedInstallerType' -RootOnly
		if (-not $nestedType) {
			$nestedType = Get-WinGetYamlScalarValue -YamlText $YamlText -Key 'NestedInstallerType' -RootOnly
		}
		if ($nestedType -eq 'portable' -or [IO.Path]::GetExtension($relativePath) -notin @('.exe', '.msi')) {
			throw [IO.InvalidDataException]::new("Nested installer must be an installable EXE or MSI: '$relativePath'.")
		}

		$rootPath = (Resolve-Path -LiteralPath $AppFolderPath -ErrorAction Stop).ProviderPath.TrimEnd('\') + '\'
		$installerPath = [IO.Path]::GetFullPath($relativePath.Replace('/', '\'), $rootPath)
		if (-not $installerPath.StartsWith($rootPath, [StringComparison]::OrdinalIgnoreCase)) {
			throw [IO.InvalidDataException]::new("Nested installer path escapes the app folder: '$relativePath'.")
		}
		if (-not (Test-Path -LiteralPath $installerPath -PathType Leaf -ErrorAction Stop)) {
			throw [IO.InvalidDataException]::new("Nested installer file not found: '$relativePath'.")
		}
		for ($itemPath = $installerPath; $itemPath.Length -ge $rootPath.Length; $itemPath = [IO.Path]::GetDirectoryName($itemPath)) {
			if ([IO.File]::GetAttributes($itemPath) -band [IO.FileAttributes]::ReparsePoint) {
				throw [IO.InvalidDataException]::new("Nested installer path contains a reparse point: '$relativePath'.")
			}
		}
		$relativePath = [IO.Path]::GetRelativePath($rootPath, $installerPath)
	}

	$switches = Get-WinGetYamlSection -YamlText $selectedYaml -Key 'InstallerSwitches'
	$silentSwitch = Get-WinGetYamlScalarValue -YamlText $switches -Key 'Silent'
	if (-not $silentSwitch) {
		$switches = Get-WinGetYamlSection -YamlText $YamlText -Key 'InstallerSwitches'
		$silentSwitch = Get-WinGetYamlScalarValue -YamlText $switches -Key 'Silent'
	}

	[pscustomobject]@{ RelativePath = $relativePath; SilentSwitch = $silentSwitch }
}
    
function Add-Win32DependencySilentInstallCommands {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$ParentAppName,
        [Parameter(Mandatory = $true)]
        [string]$ParentAppFolderPath,
        [Parameter(Mandatory = $true)]
        [string]$OrchestrationPath,
        [string]$SubFolder
    )
    
    # Discover WinGet dependency manifests under the downloaded Win32 app folder
    $dependenciesFolderPath = Join-Path -Path $ParentAppFolderPath -ChildPath 'Dependencies'
    if (-not (Test-Path -Path $dependenciesFolderPath -PathType Container)) {
        return 0
    }
    
    WriteLog "Dependencies folder detected for '$ParentAppName': $dependenciesFolderPath"
    
    # Require YAML manifests to generate silent install commands
    $dependencyYamlFiles = Get-ChildItem -Path $dependenciesFolderPath -Filter "*.yaml" -File -ErrorAction SilentlyContinue
    if (-not $dependencyYamlFiles -or $dependencyYamlFiles.Count -eq 0) {
        WriteLog "Dependencies folder exists for '$ParentAppName' but no .yaml files were found. Cannot generate dependency install commands."
        return 5
    }
    
    # Build the VM install base path for dependency payloads on the Apps media.
    $vmBasePath = "%FFUAppsRoot%\win32\$ParentAppName"
    if (-not [string]::IsNullOrEmpty($SubFolder)) {
        $vmBasePath = "$vmBasePath\$SubFolder"
    }
    $vmDependenciesBasePath = "$vmBasePath\Dependencies"
    
    # Process each dependency manifest and add it to WinGetWin32Apps.json
    foreach ($yamlFile in $dependencyYamlFiles) {
        WriteLog "Processing dependency manifest '$($yamlFile.Name)' for '$ParentAppName'"
        try {
            $yamlText = Get-Content -Path $yamlFile.FullName -Raw -ErrorAction Stop
    
            $packageIdentifier = Get-WinGetYamlScalarValue -YamlText $yamlText -Key 'PackageIdentifier'
            $packageName = Get-WinGetYamlScalarValue -YamlText $yamlText -Key 'PackageName'
    
            if ([string]::IsNullOrWhiteSpace($packageIdentifier)) {
                $packageIdentifier = $yamlFile.BaseName
            }
            if ([string]::IsNullOrWhiteSpace($packageName)) {
                $packageName = $yamlFile.BaseName
            }
    
            # Add dependency entry (de-duped) and ensure it sorts before the parent app
            $depResult = Add-Win32SilentInstallCommand -AppFolder $packageName -AppFolderPath $dependenciesFolderPath -OrchestrationPath $OrchestrationPath -YamlFilePath $yamlFile.FullName -BasePathOverride $vmDependenciesBasePath -PackageIdentifier $packageIdentifier -DependencyFor $ParentAppName -SkipRemoveOnFailure
            if ($depResult -ne 0) {
                WriteLog "Failed to generate dependency install command for '$packageName' (PackageIdentifier='$packageIdentifier') under '$ParentAppName'."
                return 5
            }
        }
        catch {
            WriteLog "Failed to process dependency YAML '$($yamlFile.FullName)': $($_.Exception.Message)"
            return 5
        }
    }
    
    return 0
}
    
function Test-WinGetMsiExplicitTarget {
	param(
		[string]$Arguments,
		[string]$AppName
	)

	# Keep quoted MSI paths and PROPERTY="..." values intact when looking for package selectors.
	$tokenMatches = [regex]::Matches($Arguments, '\G(?:\s+|(?<token>(?>[^\s"\\]+|\\[\\"]|\\(?![\\"])|"(?:[^"\\]|\\.)*")+))')
	if ($tokenMatches.Count -eq 0 -or ($tokenMatches[-1].Index + $tokenMatches[-1].Length) -ne $Arguments.Length) {
		throw "Arguments for '$AppName' contain an unmatched double quote."
	}

	$tokens = @(foreach ($tokenMatch in $tokenMatches) {
		if ($tokenMatch.Groups['token'].Success) { $tokenMatch.Groups['token'].Value }
	})
	$selectorPattern = '^(?<option>[-/](?:i|package|a|x|uninstall|f[poedcaumsv]*|j[um]?|p|update))(?<target>"[^"]*")?$'
	$hasExplicitTarget = $false
	for ($index = 0; $index -lt $tokens.Count; $index++) {
		$optionText = $tokens[$index]
		if ($optionText.StartsWith('"')) { $optionText = $optionText.Trim('"') }
		$selector = [regex]::Match($optionText, $selectorPattern, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
		if (-not $selector.Success) { continue }

		$option = $selector.Groups['option'].Value
		$target = $selector.Groups['target'].Value
		if (-not $selector.Groups['target'].Success -and $index + 1 -lt $tokens.Count) {
			$target = $tokens[$index + 1]
		}
		if ([string]::IsNullOrWhiteSpace($target.Trim('"')) -or $target -match '^[-/]|^[a-z_]\w*=') {
			throw "Arguments for '$AppName' specify $option without a package or product code. Enter only installer switches to use FFU's MSI path."
		}
		$hasExplicitTarget = $true
	}
	return $hasExplicitTarget
}

function Add-Win32SilentInstallCommand {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory = $true)]
        [string]$AppFolder,
        [Parameter(Mandatory = $true)]
        [string]$AppFolderPath,
        [Parameter(Mandatory = $true)]
        [string]$OrchestrationPath,
        [string]$SubFolder,
        [string]$YamlFilePath,
        [string]$BasePathOverride,
        [string]$PackageIdentifier,
        [string]$DependencyFor,
        [switch]$SkipRemoveOnFailure,
		[string]$InstallerArguments,
		[string]$InstallerArchitecture
    )
    
    $appName = $AppFolder
    $appFolderPath = $AppFolderPath
    
	# Resolve declared ZIP installers before looking for top-level binaries.
	$yamlFile = if ($YamlFilePath) {
		Get-Item -LiteralPath $YamlFilePath -ErrorAction Stop
	}
	else {
		Get-ChildItem -LiteralPath $appFolderPath -Filter '*.yaml' -File -ErrorAction Stop | Select-Object -First 1
	}
	if ($null -eq $yamlFile) {
		WriteLog "No exported WinGet YAML manifest was found for '$appName' in '$appFolderPath'."
		return 6
	}
	$yamlText = Get-Content -LiteralPath $yamlFile.FullName -Raw -ErrorAction Stop
	if ([string]::IsNullOrWhiteSpace($yamlText)) {
		WriteLog "The exported WinGet YAML manifest for '$appName' is empty: '$($yamlFile.FullName)'."
		return 6
	}
	if (-not $InstallerArchitecture -and -not $DependencyFor) {
		$InstallerArchitecture = $SubFolder
	}

	try {
		$nestedInstaller = Get-WinGetNestedInstaller -YamlText $yamlText -Architecture $InstallerArchitecture -AppFolderPath $appFolderPath
	}
	catch [IO.InvalidDataException] {
		WriteLog "Could not resolve nested installer for '$appName' in '$appFolderPath': $($_.Exception.Message)"
		if (-not $SkipRemoveOnFailure) {
			Remove-Item -LiteralPath $appFolderPath -Recurse -Force
		}
		return 6
	}

	$resolvedRelativePath = if ($nestedInstaller) { $nestedInstaller.RelativePath }
	if ($resolvedRelativePath) {
		WriteLog "Selected installer for '$appName' from NestedInstallerFiles: $resolvedRelativePath"
	}
	else {
		$installerCandidates = @(Get-ChildItem -LiteralPath $appFolderPath -File -ErrorAction Stop | Where-Object { $_.Extension -in @('.exe', '.msi') })
		if ($installerCandidates.Count -eq 0) {
			WriteLog "No win32 app installers were found. Skipping the inclusion of $AppFolder"
			if (-not $SkipRemoveOnFailure) {
				Remove-Item -LiteralPath $appFolderPath -Recurse -Force
			}
			return 1
		}

		# Multiple WinGet exports share a folder for dependencies. Match the installer to its manifest.
		if ($installerCandidates.Count -gt 1) {
			$installerCandidates = @($installerCandidates | Where-Object BaseName -eq $yamlFile.BaseName)
		}
		$installer = if ($installerCandidates.Count -eq 1) {
			$installerCandidates[0]
		}
		else {
			$msis = @($installerCandidates | Where-Object Extension -eq '.msi')
			$exes = @($installerCandidates | Where-Object Extension -eq '.exe')
			if ($msis.Count -eq 1) { $msis[0] }
			elseif ($exes.Count -eq 1) { $exes[0] }
		}
		if ($null -eq $installer) {
			WriteLog "Could not select one installer for '$appName' matching '$($yamlFile.Name)' in '$appFolderPath'."
			if (-not $SkipRemoveOnFailure) {
				Remove-Item -LiteralPath $appFolderPath -Recurse -Force
			}
			return 6
		}
		$resolvedRelativePath = $installer.Name
		WriteLog "Selected top-level installer for '$appName': $resolvedRelativePath"
	}

	$hasInstallerArguments = -not [string]::IsNullOrWhiteSpace($InstallerArguments)
	$silentInstallSwitch = if ($hasInstallerArguments) {
		$InstallerArguments
	}
	elseif ($nestedInstaller) {
		$nestedInstaller.SilentSwitch
	}
	else {
		$globalSilentMatch = [regex]::Match($yamlText, 'Silent:\s*(.+)', [Text.RegularExpressions.RegexOptions]::IgnoreCase)
		$globalSilentMatch.Groups[1].Value.Trim().Trim("'").Trim('"')
	}
	if (-not $silentInstallSwitch) {
		WriteLog "Silent install switch for $appName could not be found. Skipping the inclusion of $appName."
		if (-not $SkipRemoveOnFailure) {
			Remove-Item -LiteralPath $appFolderPath -Recurse -Force
		}
		return 2
	}
    
    # Build the VM install base path on the Apps media.
    $basePath = $null
    if (-not [string]::IsNullOrWhiteSpace($BasePathOverride)) {
        $basePath = $BasePathOverride
    }
    else {
        $basePath = "%FFUAppsRoot%\win32\$AppFolder"
        if (-not [string]::IsNullOrEmpty($SubFolder)) {
            $basePath = "$basePath\$SubFolder"
        }
    }
    
    # Build final command/arguments
    if ([IO.Path]::GetExtension($resolvedRelativePath) -ieq ".exe") {
        $silentInstallCommand = "$basePath\$resolvedRelativePath"
    }
    else {
        $silentInstallCommand = "msiexec"
		if ($hasInstallerArguments -and (Test-WinGetMsiExplicitTarget -Arguments $silentInstallSwitch -AppName $appName)) {
			if (-not [string]::IsNullOrEmpty($SubFolder)) {
				throw "Arguments for '$appName' specify an MSI path or product code for an architecture-specific installer. Enter only switches to use each architecture's MSI."
			}
		}
		else {
			$silentInstallSwitch = "/i `"$basePath\$resolvedRelativePath`" $silentInstallSwitch"
		}
    }
    # Path to the JSON file
    $wingetWin32AppsJson = "$OrchestrationPath\WinGetWin32Apps.json"
    
    # Serialize access to WinGetWin32Apps.json to prevent corruption when multiple apps are processed in parallel
    $mutexName = Get-WinGetWin32AppsJsonMutexName -WinGetWin32AppsJsonPath $wingetWin32AppsJson
    $addOutcome = Invoke-WithNamedMutex -MutexName $mutexName -TimeoutSeconds 60 -ScriptBlock {
        # Initialize or load existing JSON data
        $appsData = @()
        if (Test-Path -Path $wingetWin32AppsJson) {
            try {
                [array]$appsData = Get-Content -Path $wingetWin32AppsJson -Raw | ConvertFrom-Json
                if ($null -eq $appsData) {
                    $appsData = @()
                }
            }
            catch {
                # Backup the corrupted file so the build can continue
                $timestamp = Get-Date -Format 'yyyyMMdd_HHmmss'
                $backupPath = "$wingetWin32AppsJson.corrupt.$timestamp"
                try {
                    Copy-Item -Path $wingetWin32AppsJson -Destination $backupPath -Force
                    WriteLog "WinGetWin32Apps.json could not be parsed. Backed up corrupt file to '$backupPath' and rebuilding."
                }
                catch {
                    WriteLog "WinGetWin32Apps.json could not be parsed and backup failed: $($_.Exception.Message). Rebuilding anyway."
                }
    
                $appsData = @()
            }
        }
    
        # De-dupe dependencies and repeated entries across apps by PackageIdentifier first, then by command+args
        $isDuplicate = $false
        if (-not [string]::IsNullOrWhiteSpace($PackageIdentifier)) {
            $existingById = $appsData | Where-Object { $_.PSObject.Properties['PackageIdentifier'] -and $_.PackageIdentifier -eq $PackageIdentifier } | Select-Object -First 1
            if ($existingById) {
                $isDuplicate = $true
            }
        }
    
        if (-not $isDuplicate) {
            $existingByCommand = $appsData | Where-Object {
                $_.PSObject.Properties['CommandLine'] -and $_.PSObject.Properties['Arguments'] -and
                $_.CommandLine -eq $silentInstallCommand -and $_.Arguments -eq $silentInstallSwitch
            } | Select-Object -First 1
            if ($existingByCommand) {
                $isDuplicate = $true
            }
        }
    
        if ($isDuplicate) {
            WriteLog "Skipping duplicate Win32 install entry: Name='$appName' PackageIdentifier='$PackageIdentifier'"
            return @{
                Added  = $false
                Reason = 'Duplicate'
            }
        }
    
        # Calculate next priority (always set, even if the file exists but is empty)
        $highestPriority = if ($appsData.Count -gt 0) { $appsData.Count + 1 } else { 1 }
    
        # Create new app entry
        $entryName = $appName
        if ([string]::IsNullOrWhiteSpace($DependencyFor)) {
            if (-not [string]::IsNullOrEmpty($SubFolder)) {
                $entryName = "$appName ($SubFolder)"
            }
        }
    
        $newApp = [PSCustomObject]@{
            Priority    = $highestPriority
            Name        = $entryName
            CommandLine = $silentInstallCommand
            Arguments   = $silentInstallSwitch
        }
    
        # Add metadata for dependency ordering and dedupe tracking (ignored by installer script)
        if (-not [string]::IsNullOrWhiteSpace($DependencyFor)) {
            $newApp | Add-Member -NotePropertyName DependencyFor -NotePropertyValue $DependencyFor -Force
        }
        if (-not [string]::IsNullOrWhiteSpace($PackageIdentifier)) {
            $newApp | Add-Member -NotePropertyName PackageIdentifier -NotePropertyValue $PackageIdentifier -Force
        }
    
        # Write the updated JSON file using a temp+rename to reduce partial-write risk
        $appsData += $newApp
        $jsonText = $appsData | ConvertTo-Json -Depth 10
        Set-FileContentAtomic -Path $wingetWin32AppsJson -Content $jsonText
    
        return @{
            Added    = $true
            App      = $newApp
            Priority = $highestPriority
        }
    }
    
    if ($addOutcome -and $addOutcome.Added) {
        WriteLog "Added $($addOutcome.App.Name) to WinGetWin32Apps.json with priority $($addOutcome.Priority)"
        return 0
    }
    
    # Duplicate (or unexpected no-op) treated as success
    return 0
}

# --------------------------------------------------------------------------
# SECTION: Module Export
# --------------------------------------------------------------------------

# Export functions needed by both BuildFFUVM and the UI Core module
Export-ModuleMember -Function Get-Application, Get-Apps, Start-WingetAppDownloadTask, Confirm-WinGetInstallation, Get-WinGetComponentStatus, Get-WinGetRequiredModuleVersion, Get-WinGetAvailableUpdates, Add-Win32SilentInstallCommand, Install-WinGet