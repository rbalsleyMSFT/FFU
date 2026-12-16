#Requires -Version 7.6

<#
.SYNOPSIS
Creates FFU deployment USB drives from an existing WinPE deploy ISO and staged payloads.
.DESCRIPTION
Load settings with -ConfigFile or pass them on the command line. Explicit CLI
settings override JSON. Without a disk selector, the script offers all eligible
USB drives. External USB disks require -AllowExternalHardDiskMedia. The script
previews the selection before asking to erase it.
.EXAMPLE
.\USBImagingToolCreator.ps1 -ConfigFile .\USBConfig.json -WhatIf
.EXAMPLE
.\USBImagingToolCreator.ps1 -DeployISOPath D:\Media\WinPE_FFU_Deploy_x64.iso -StagingRoot C:\FFUStaging -ExportConfigFile .\USBConfig.json
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High', PositionalBinding = $false)]
param(
	[Parameter(Position = 0)]
	[string]$DeployISOPath,
	[string]$ConfigFile,
	[string]$ExportConfigFile,
	[string]$StagingRoot,
	[string]$FFUFolder,
	[string]$DriversFolder,
	[string]$PPKGFolder,
	[string]$UnattendFolder,
	[string]$AutopilotFolder,
	[bool]$CopyFFU = $true,
	[string[]]$FFUFiles,
	[bool]$CopyDrivers = $true,
	[string[]]$DriverModels,
	[bool]$CopyPPKG,
	[bool]$CopyAutopilot,
	[bool]$CopyUnattend,
	[ValidateSet('x64', 'arm64')]
	[string]$WindowsArch = 'x64',
	[string]$UnattendX64FilePath,
	[string]$UnattendArm64FilePath,
	[ValidateSet('Legacy', 'None', 'Prompt', 'Template', 'Prefixes', 'SerialComputerNames')]
	[string]$DeviceNamingMode = 'Legacy',
	[string]$DeviceNameTemplate,
	[string[]]$DeviceNamePrefixes,
	[string]$DeviceNamePrefixesPath,
	[string[]]$DeviceNameSerialComputerNames,
	[string]$DeviceNameSerialComputerNamesPath,
	[hashtable]$USBDriveList,
	[uint32[]]$USBDriveNumbers,
	[switch]$AllUSBDrives,
	[bool]$AllowExternalHardDiskMedia,
	[ValidateRange(0, [int]::MaxValue)]
	[int]$MaxUSBDrives = 5,
	[switch]$DisableAutoPlay
)

function Resolve-CreatorPath {
	param([string]$Path, [string]$BasePath)

	if ([string]::IsNullOrWhiteSpace($Path)) {
		throw 'A path cannot be empty.'
	}
	if ([IO.Path]::IsPathRooted($Path) -and -not [IO.Path]::IsPathFullyQualified($Path)) {
		throw "Use a fully qualified path or a relative path instead of '$Path'."
	}
	$resolvedPath = [IO.Path]::GetFullPath($Path, $BasePath)
	if ($resolvedPath -match '^\\\\[?.]\\') {
		throw "Use a local or UNC file path instead of the device path '$Path'."
	}
	return $resolvedPath
}

function ConvertTo-CreatorDriveList {
	param([System.Collections.IDictionary]$DriveList)

	if ($null -eq $DriveList -or $DriveList.Count -eq 0) {
		throw 'USBDriveList must select at least one USB drive by model and UniqueId. Omit the key to use drive discovery.'
	}

	$normalized = @{}
	foreach ($model in $DriveList.Keys) {
		if ($model -isnot [string] -or [string]::IsNullOrWhiteSpace($model) -or $normalized.ContainsKey($model.Trim())) {
			throw 'USBDriveList must contain distinct, nonempty model names.'
		}
		$ids = @($DriveList[$model])
		if ($ids.Count -eq 0) {
			throw "USBDriveList must include at least one UniqueId for '$model'."
		}
		$normalizedIds = @(
			foreach ($id in $ids) {
				if ($id -isnot [string] -or [string]::IsNullOrWhiteSpace(($id -split ':', 2)[0])) {
					throw "USBDriveList contains an invalid UniqueId for '$model'."
				}
				($id -split ':', 2)[0].Trim()
			}
		)
		$normalized[$model.Trim()] = @($normalizedIds | Sort-Object -Unique)
	}
	return $normalized
}

function Get-CreatorSettings {
	param(
		[System.Collections.IDictionary]$Defaults,
		[System.Collections.IDictionary]$Options,
		[System.Collections.IDictionary]$Parameters,
		[string]$WorkingDirectory,
		[string]$Selector
	)

	$config = @{}
	if ($Options.ContainsKey('ConfigFile')) {
		$configPath = Resolve-CreatorPath -Path $Options.ConfigFile -BasePath $WorkingDirectory
		try {
			$config = Get-Content -LiteralPath $configPath -Raw -ErrorAction Stop |
				ConvertFrom-Json -AsHashtable -NoEnumerate -DateKind String -ErrorAction Stop
		}
		catch {
			throw "Cannot load Creator configuration '$configPath': $($_.Exception.Message)"
		}
		if ($config -isnot [System.Collections.IDictionary]) {
			throw "Creator configuration '$configPath' must be a JSON object."
		}
		$configValues = @{}
		foreach ($key in $config.Keys) {
			if (-not $Defaults.Contains($key)) {
				throw "Unknown Creator configuration key '$key' in '$configPath'."
			}
			if ($configValues.ContainsKey($key)) {
				throw "Duplicate Creator configuration key '$key' in '$configPath'."
			}
			$configValues[$key] = $config[$key]
		}
		$config = $configValues
	}

	$settings = [ordered]@{}
	foreach ($key in $Defaults.Keys) {
		$basePath = $WorkingDirectory
		if ($Options.ContainsKey($key)) {
			$value = $Options[$key]
			if ($value -is [switch]) { $value = [bool]$value }
		}
		elseif ($config.Contains($key) -and ($key -ne 'USBDriveList' -or -not $Selector)) {
			$value = $config[$key]
			if ($null -eq $value -and ($null -eq $Defaults[$key] -or $key -eq 'StagingRoot')) {
				$settings[$key] = $Defaults[$key]
				continue
			}
			$basePath = [IO.Path]::GetDirectoryName($configPath)
		}
		else {
			$settings[$key] = $Defaults[$key]
			continue
		}

		switch ($Parameters[$key].ParameterType.Name) {
			'String' {
				if ($value -isnot [string] -or [string]::IsNullOrWhiteSpace($value)) {
					throw "$key must be a nonempty string."
				}
				if ($key -eq 'StagingRoot' -or $key -match '(?:Path|Folder)$') {
					$value = Resolve-CreatorPath -Path $value -BasePath $basePath
				}
			}
			'String[]' {
				if ($value -isnot [array]) { throw "$key must be an array of strings." }
				foreach ($entry in $value) {
					if ($entry -isnot [string] -or [string]::IsNullOrWhiteSpace($entry)) {
						throw "$key must contain only nonempty strings."
					}
				}
				if ($key -eq 'FFUFiles') {
					$value = @(foreach ($entry in $value) { Resolve-CreatorPath -Path $entry -BasePath $basePath })
				}
			}
			{ $_ -in 'Boolean', 'SwitchParameter' } {
				if ($value -isnot [bool]) { throw "$key must be true or false." }
			}
			'Int32' {
				if (($value -isnot [int] -and $value -isnot [long]) -or $value -lt 0 -or $value -gt [int]::MaxValue) {
					throw "$key must be a non-negative integer."
				}
				$value = [int]$value
			}
			'Hashtable' {
				if ($value -isnot [System.Collections.IDictionary]) { throw "$key must be an object mapping models to UniqueIds." }
				$value = ConvertTo-CreatorDriveList -DriveList $value
			}
		}

		# JSON values do not go through PowerShell parameter binding.
		$allowedValues = $Parameters[$key].Attributes | Where-Object { $_ -is [Management.Automation.ValidateSetAttribute] }
		if ($allowedValues -and $value -notin $allowedValues.ValidValues) {
			throw "$key must be one of: $($allowedValues.ValidValues -join ', ')."
		}
		$settings[$key] = $value
	}

	return $settings
}

function Get-CreatorAssetFolder {
	param([System.Collections.IDictionary]$Settings, [string]$Asset)

	return $Settings["${Asset}Folder"] ?? [IO.Path]::Combine($Settings.StagingRoot, $Asset)
}

function Get-CreatorCopyBytes {
	param([System.IO.FileSystemInfo]$Source, [switch]$ExcludePlaceholder, [switch]$RequireFile)

	$bytes = 0L
	$hasFile = $false
	$items = if ($Source.PSIsContainer) {
		$Source
		Get-ChildItem -LiteralPath $Source.FullName -Force -Recurse -ErrorAction Stop
	} else {
		$Source
	}
	foreach ($item in $items) {
		if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
			throw "Use a direct staging path instead of the file or directory link '$($item.FullName)'."
		}
		if (-not $item.PSIsContainer) {
			if ($ExcludePlaceholder -and $item.Name -eq '.gitkeep') { continue }
			if ($item.Length -gt 0) { $hasFile = $true }
			$bytes += [long]([math]::Ceiling($item.Length / 4KB) * 4KB)
		}
		# Estimate space for filesystem metadata as well as file data.
		$bytes += 4KB
	}
	if ($RequireFile -and -not $hasFile) { throw "No driver files found in '$($Source.FullName)'." }
	return $bytes
}

function New-CreatorCopy {
	param(
		[System.IO.FileSystemInfo]$Source,
		[string]$ContentName,
		[string]$Destination = '',
		[switch]$ExcludePlaceholder,
		[switch]$RequireFile
	)

	[pscustomobject]@{
		Source = $Source.FullName
		ContentName = $ContentName
		Destination = $Destination
		IsDirectory = $Source.PSIsContainer
		ExcludePlaceholder = [bool]$ExcludePlaceholder
		Bytes = Get-CreatorCopyBytes -Source $Source -ExcludePlaceholder:$ExcludePlaceholder -RequireFile:$RequireFile
	}
}

function Get-CreatorDriverCopies {
	param([System.Collections.IDictionary]$Settings, [System.Collections.IDictionary]$GeneratedFiles)

	$driversFolder = Get-CreatorAssetFolder -Settings $Settings -Asset 'Drivers'
	$models = $Settings.DriverModels
	if ($null -eq $models) {
		if (Test-Path -LiteralPath $driversFolder -PathType Container -ErrorAction Stop) {
			New-CreatorCopy -Source (Get-Item -LiteralPath $driversFolder -Force -ErrorAction Stop) -ContentName 'Drivers' -Destination 'Drivers' -ExcludePlaceholder
		}
		elseif ($Settings.DriversFolder -or (Test-Path -LiteralPath $driversFolder -ErrorAction Stop)) {
			throw "DriversFolder does not point to an existing directory: '$driversFolder'."
		}
		else {
			Write-Verbose "No Drivers folder found at '$driversFolder'."
		}
		return
	}
	if ($models.Count -eq 0) {
		throw 'DriverModels cannot be empty. Omit it to copy all models or set CopyDrivers to false.'
	}

	$driverCopies = @(foreach ($model in ($models | Sort-Object -Unique)) {
		if ($model -notmatch '^[^\\/:*?"<>|]+\\[^\\/:*?"<>|]+$' -or ($model -split '\\' | Where-Object { $_ -match '[. ]$' })) {
			throw "Invalid driver model '$model'. Use Make\Model relative to DriversFolder."
		}
		$folderPath = [IO.Path]::Combine($driversFolder, $model)
		$hasFolder = Test-Path -LiteralPath $folderPath -PathType Container -ErrorAction Stop
		$hasWim = Test-Path -LiteralPath "$folderPath.wim" -PathType Leaf -ErrorAction Stop
		if (-not ($hasFolder -or $hasWim)) {
			throw "Driver model '$model' not found in '$driversFolder'. Expected a model folder or .wim file."
		}
		if ($hasFolder) {
			New-CreatorCopy -Source (Get-Item -LiteralPath $folderPath -Force -ErrorAction Stop) -ContentName 'Drivers' -Destination "Drivers\$model" -ExcludePlaceholder -RequireFile
		}
		if ($hasWim) {
			$make = [IO.Path]::GetDirectoryName($model)
			New-CreatorCopy -Source (Get-Item -LiteralPath "$folderPath.wim" -Force -ErrorAction Stop) -ContentName 'Drivers' -Destination "Drivers\$make" -RequireFile
		}
	})

	$mappingPath = [IO.Path]::Combine($driversFolder, 'DriverMapping.json')
	if (Test-Path -LiteralPath $mappingPath -PathType Leaf -ErrorAction Stop) {
		try {
			$mapping = Get-Content -LiteralPath $mappingPath -Raw -ErrorAction Stop |
				ConvertFrom-Json -AsHashtable -NoEnumerate -DateKind String -ErrorAction Stop
			$selectedMappings = @(foreach ($entry in @($mapping)) {
				if ($entry -isnot [System.Collections.IDictionary] -or [string]::IsNullOrWhiteSpace($entry.DriverPath)) {
					throw 'Each entry must have a DriverPath.'
				}
				if ([IO.Path]::IsPathRooted($entry.DriverPath)) { continue }
				$driverPath = [IO.Path]::GetFullPath($entry.DriverPath, $driversFolder)
				foreach ($copy in $driverCopies) {
					if ($driverPath -eq $copy.Source -or
						($copy.IsDirectory -and $driverPath.StartsWith("$($copy.Source)\", [StringComparison]::OrdinalIgnoreCase) -and
							(Test-Path -LiteralPath $driverPath -ErrorAction Stop))) {
						$entry
						break
					}
				}
			})
			if ($selectedMappings.Count -gt 0) {
				$json = ConvertTo-Json -InputObject $selectedMappings -Depth 100 -WarningAction Stop -ErrorAction Stop
				$GeneratedFiles['Drivers\DriverMapping.json'] = [Text.Encoding]::UTF8.GetBytes($json)
			}
		}
		catch {
			throw "Cannot filter driver mappings from '$mappingPath': $($_.Exception.Message)"
		}
	}
	$driverCopies
}

function Set-CreatorUnattendComputerName {
	param([xml]$Unattend, [string]$WindowsArch, [string]$Mode, [string]$Template, [bool]$HasPrefixes)

	$root = $Unattend.DocumentElement
	$ns = $root.NamespaceURI
	$namespaces = [Xml.XmlNamespaceManager]::new($Unattend.NameTable)
	$namespaces.AddNamespace('un', $ns)
	$specialize = $root.SelectSingleNode("un:settings[@pass='specialize']", $namespaces)
	if ($null -eq $specialize) {
		$specialize = $Unattend.CreateElement('settings', $ns)
		$specialize.SetAttribute('pass', 'specialize')
		$firstSettings = $root.SelectSingleNode('un:settings', $namespaces)
		$null = $root.InsertBefore($specialize, $firstSettings)
	}
	$component = $specialize.SelectSingleNode("un:component[@name='Microsoft-Windows-Shell-Setup']", $namespaces)
	if ($null -eq $component) {
		$component = $Unattend.CreateElement('component', $ns)
		$component.SetAttribute('name', 'Microsoft-Windows-Shell-Setup')
		$component.SetAttribute('processorArchitecture', $(if ($WindowsArch -eq 'arm64') { 'arm64' } else { 'amd64' }))
		$component.SetAttribute('publicKeyToken', '31bf3856ad364e35')
		$component.SetAttribute('language', 'neutral')
		$component.SetAttribute('versionScope', 'nonSxS')
		$null = $specialize.InsertBefore($component, $specialize.SelectSingleNode('un:component', $namespaces))
	}
	$computerName = $component.SelectSingleNode('un:ComputerName', $namespaces)
	if ($null -eq $computerName) {
		$computerName = $Unattend.CreateElement('ComputerName', $ns)
		$computerName.InnerText = if ($Mode -eq 'Legacy' -and -not $HasPrefixes) { 'MyComputer' } else { '*' }
		$null = $component.AppendChild($computerName)
	}
	if ($Mode -eq 'Prompt') { $computerName.InnerText = 'MyComputer' }
	if ($Mode -eq 'Template') { $computerName.InnerText = $Template }
}

function Add-CreatorUnattendPayload {
	param([System.Collections.IDictionary]$Settings, [System.Collections.IDictionary]$GeneratedFiles)

	$folder = Get-CreatorAssetFolder -Settings $Settings -Asset 'Unattend'
	$mode = $Settings.DeviceNamingMode
	$arch = $Settings.WindowsArch
	$path = if ($arch -eq 'arm64') { $Settings.UnattendArm64FilePath } else { $Settings.UnattendX64FilePath }
	if (-not $path) { $path = [IO.Path]::Combine($folder, "unattend_$arch.xml") }

	$unattend = [xml]::new()
	$unattend.PreserveWhitespace = $true
	try {
		$reader = [Xml.XmlReader]::Create($path)
		try { $unattend.Load($reader) } finally { $reader.Dispose() }
		if ($unattend.DocumentElement.LocalName -ne 'unattend' -or
			$unattend.DocumentElement.NamespaceURI -ne 'urn:schemas-microsoft-com:unattend') {
			throw 'Expected an unattend root element with the Windows unattend namespace.'
		}
	}
	catch {
		throw "Cannot load unattend XML '$path': $($_.Exception.Message)"
	}

	$template = ([string]$Settings.DeviceNameTemplate).Trim()
	if ($mode -eq 'Template' -and (-not $template -or ($template -replace '(?i)%serial%', '') -match '%')) {
		throw 'DeviceNamingMode Template requires DeviceNameTemplate. Only the %serial% variable is supported.'
	}

	$sourcePaths = @($path)
	$hasPrefixes = $false
	if ($mode -eq 'Legacy') {
		$prefixPath = $Settings.DeviceNamePrefixesPath ?? [IO.Path]::Combine($folder, 'prefixes.txt')
		if ($Settings.DeviceNamePrefixesPath -or (Test-Path -LiteralPath $prefixPath -PathType Leaf -ErrorAction Stop)) {
			$GeneratedFiles['Unattend\prefixes.txt'] = [IO.File]::ReadAllBytes($prefixPath)
			$sourcePaths += $prefixPath
			$hasPrefixes = $true
		}
	}
	elseif ($mode -in 'Prefixes', 'SerialComputerNames') {
		$isSerial = $mode -eq 'SerialComputerNames'
		$fileName = if ($isSerial) { 'SerialComputerNames.csv' } else { 'prefixes.txt' }
		$sourcePath = if ($isSerial) { $Settings.DeviceNameSerialComputerNamesPath } else { $Settings.DeviceNamePrefixesPath }
		$entries = if ($isSerial) { $Settings.DeviceNameSerialComputerNames } elseif ($mode -eq 'Prefixes') { $Settings.DeviceNamePrefixes }
		$lines = @(foreach ($entry in $entries) { $entry.Trim() })
		$readPath = if ($sourcePath) { $sourcePath } else { [IO.Path]::Combine($folder, $fileName) }
		if ($lines.Count -eq 0) {
			$lines = @(Get-Content -LiteralPath $readPath -ErrorAction Stop | ForEach-Object { $_.Trim() } | Where-Object { $_ })
			$sourcePaths += $readPath
		}
		if ($lines.Count -eq 0) {
			throw "DeviceNamingMode $mode requires entries for $fileName."
		}
		if ($isSerial) {
			$rows = @($lines | ConvertFrom-Csv -WarningAction Stop -ErrorAction Stop)
			$validRows = @($rows | Where-Object {
				-not [string]::IsNullOrWhiteSpace($_.SerialNumber) -and -not [string]::IsNullOrWhiteSpace($_.ComputerName)
			})
			if ($validRows.Count -eq 0) {
				throw 'SerialComputerNames.csv requires SerialNumber and ComputerName headers and at least one complete row.'
			}
		}
		$GeneratedFiles["Unattend\$fileName"] = [Text.Encoding]::UTF8.GetBytes(($lines -join "`r`n") + "`r`n")
	}

	if ($mode -eq 'None') {
		$GeneratedFiles['Unattend\Unattend.xml'] = [IO.File]::ReadAllBytes($path)
	}
	else {
		Set-CreatorUnattendComputerName -Unattend $unattend -WindowsArch $arch -Mode $mode -Template $template -HasPrefixes $hasPrefixes
		$stream = [IO.MemoryStream]::new()
		try {
			$unattend.Save($stream)
			$GeneratedFiles['Unattend\Unattend.xml'] = $stream.ToArray()
		}
		finally { $stream.Dispose() }
	}
	$sourcePaths
}

function Get-CreatorSourceDiskNumbers {
				param([string[]]$Paths)

				foreach ($path in ($Paths | Where-Object { $_ } | Sort-Object -Unique)) {
					$item = Get-Item -LiteralPath $path -Force -ErrorAction Stop
					if ($item.FullName -match '^\\\\[?.]\\') { throw "Cannot verify the disk hosting the device path '$path'." }
					$localPath = $item.FullName
					if ($item.PSDrive.DisplayRoot -like '\\*' -and $localPath -notlike '\\*') {
						$localPath = [IO.Path]::Combine($item.PSDrive.DisplayRoot, $localPath.Substring(3))
					}
					if ($localPath -match '^\\\\([^\\]+)\\([^\\]+)(?:\\(.*))?$') {
						$server, $share, $relativePath = $Matches[1], $Matches[2], $Matches[3]
						if ($server -notin 'localhost', '.', '127.0.0.1', '[::1]' -and ($server -split '\.')[0] -ne $env:COMPUTERNAME) {
							continue
						}
						$sharePath = (Get-SmbShare -Name $share -ErrorAction Stop).Path
						$localPath = [IO.Path]::Combine($sharePath, [string]$relativePath)
						$item = Get-Item -LiteralPath $localPath -Force -ErrorAction Stop
					}
					for ($part = $item; $null -ne $part; $part = if ($part.PSIsContainer) { $part.Parent } else { $part.Directory }) {
						if ($part.Attributes -band [IO.FileAttributes]::ReparsePoint) {
							throw "Use the direct source path instead of the file or directory link '$($part.FullName)'."
						}
					}
					$volume = Get-Volume -FilePath $localPath -ErrorAction Stop
					$partitions = @(Get-Partition -Volume $volume -ErrorAction Stop)
					if ($partitions.Count -eq 0) { throw "Cannot identify the disk hosting '$localPath'." }
					$partitions.DiskNumber
				}
			}

			function Get-CreatorDiskIssue {
				param($Disk, [uint32[]]$ProtectedDiskNumbers)

				if ($Disk.BusType -ne 'USB') { return 'not on the USB bus' }
				if ($false -ne $Disk.IsBoot -or $false -ne $Disk.IsSystem -or $Disk.BootFromDisk) { return 'a boot or system disk, or its status is unknown' }
				if ($false -ne $Disk.IsOffline -or $false -ne $Disk.IsReadOnly) { return 'offline, read-only, or its status is unknown' }
				if ($ProtectedDiskNumbers -contains $Disk.Number) { return 'hosting a source, the script, the config, or the log directory' }
				if ([string]::IsNullOrWhiteSpace($Disk.UniqueId) -or [string]::IsNullOrWhiteSpace($Disk.Path)) {
					return 'missing a verifiable disk identity'
				}
				if ($Disk.Size -le 0 -or $Disk.LogicalSectorSize -le 0) { return 'missing usable media' }
			}

			function Get-CreatorTarget {
				param(
					[System.Collections.IDictionary]$Settings,
					[string]$Selector,
					[uint32[]]$DiskNumbers,
					[uint32[]]$ProtectedDiskNumbers,
					[switch]$Preview
				)

				$driveDetails = @{}
				foreach ($device in (Get-CimInstance -ClassName Win32_DiskDrive -ErrorAction Stop)) {
					$driveDetails[[uint32]$device.Index] = $device
				}
				$inventory = @(foreach ($disk in (Get-Disk -ErrorAction Stop | Where-Object BusType -eq 'USB' | Sort-Object Number)) {
					$device = $driveDetails[$disk.Number]
					$model = ([string]$device.Model).Trim()
					$removable = $device.MediaType -eq 'Removable Media'
					$issue = Get-CreatorDiskIssue -Disk $disk -ProtectedDiskNumbers $ProtectedDiskNumbers
					if (-not $issue -and -not $model) { $issue = 'missing USB drive details' }
					if (-not $issue -and -not $removable -and -not $Settings.AllowExternalHardDiskMedia) {
						$issue = 'external media requires AllowExternalHardDiskMedia'
					}
					[pscustomobject]@{
						Number = $disk.Number
						Model = $model
						UniqueId = ([string]$disk.UniqueId -split ':', 2)[0].Trim()
						SizeGiB = [math]::Round($disk.Size / 1GB, 2)
						Media = if ($removable) { 'Removable' } else { 'External' }
						Issue = $issue
						Disk = $disk
					}
				})
				$eligible = @($inventory | Where-Object { -not $_.Issue })

				if ($Selector -eq 'USBDriveList') {
					$selected = @(foreach ($model in $Settings.USBDriveList.Keys) {
						foreach ($id in $Settings.USBDriveList[$model]) {
							$matchesById = @($inventory | Where-Object { $_.Model -eq $model -and $_.UniqueId -eq $id })
							if ($matchesById.Count -ne 1) {
								throw "USBDriveList entry '$model' with UniqueId '$id' matched $($matchesById.Count) disks. No disks will be erased."
							}
							if ($matchesById[0].Issue) {
								throw "USB disk $($matchesById[0].Number) is ineligible: $($matchesById[0].Issue)."
							}
							$matchesById[0]
						}
					})
					return $selected | Sort-Object Number -Unique
				}

				if (-not $Selector -and -not $Preview -and $eligible.Count -gt 0) {
					$eligible | Format-Table Number, Model, SizeGiB, Media, UniqueId -AutoSize | Out-Host
					do {
						$choice = ([string](Read-Host 'Enter USB disk numbers separated by commas, A or Enter for all USB drives shown, or Q to quit')).Trim()
						if ($choice -eq 'Q') { return }
						if (-not $choice -or $choice -eq 'A') { break }
						$numbers = @(foreach ($value in ($choice -split ',')) {
							$number = [uint32]0
							if ([uint32]::TryParse($value.Trim(), [ref]$number) -and $eligible.Number -contains $number) { $number }
						})
						if ($numbers.Count -eq ($choice -split ',').Count) {
							$DiskNumbers = $numbers
							$Selector = 'USBDriveNumbers'
							break
						}
						Write-Warning 'Choose only the disk numbers shown in the table.'
					} while ($true)
				}

				if ($Selector -eq 'USBDriveNumbers') {
					foreach ($number in ($DiskNumbers | Sort-Object -Unique)) {
						$target = $inventory | Where-Object Number -eq $number
						if ($null -eq $target) { throw "Disk $number is not an attached USB disk." }
						if ($target.Issue) { throw "USB disk $number is ineligible: $($target.Issue)." }
						$target
					}
					return
				}

				if ($eligible.Count -eq 0) {
					throw 'No eligible USB disks found. External USB disks require AllowExternalHardDiskMedia.'
				}
				return $eligible
			}

			function Assert-CreatorDisk {
				param($Target, [uint32[]]$ProtectedDiskNumbers, [long]$DeployBytes)

				$current = Get-Disk -Number $Target.Number -ErrorAction Stop
				$issue = Get-CreatorDiskIssue -Disk $current -ProtectedDiskNumbers $ProtectedDiskNumbers
				if ($issue) { throw "USB disk $($Target.Number) is ineligible: $issue." }
				if ($current.Path -ne $Target.Disk.Path -or $current.UniqueId -ne $Target.Disk.UniqueId -or
					$current.Size -ne $Target.Disk.Size -or $current.LogicalSectorSize -ne $Target.Disk.LogicalSectorSize) {
					throw "USB disk $($Target.Number) changed after selection. Run the script again to select the current disk."
				}

				# MBR can address only the first 2^32 logical sectors.
				$usableBytes = [math]::Min([long]$current.Size, 4294967296L * [long]$current.LogicalSectorSize)
				if ($DeployBytes -gt ($usableBytes - 2GB - 64MB)) {
					throw "USB disk $($Target.Number) does not have enough space for the 2 GiB Boot partition and the selected Deploy content."
				}
				return $current
			}

			function Get-CreatorVolumeRoot {
				param($Volume)

				if ([string]$Volume.DriveLetter -notmatch '^[A-Z]$') {
					throw 'Storage did not assign a readable drive letter.'
				}
				return "$($Volume.DriveLetter):\"
			}

			function Write-CreatorDisk {
				param($Target, $Payload, [string]$BootSource, [long]$BootBytes, [uint32[]]$ProtectedDiskNumbers, [string]$RobocopyPath)

				function Copy-CreatorFiles {
					param([string]$Source, [string]$Destination, [string]$File, [switch]$ExcludePlaceholder)

					$sourceItem = $Source
					$destinationItem = $Destination
					$arguments = @($Source, $Destination, '/COPY:DAT', '/R:5', '/W:5', '/J', '/XJ', '/NFL', '/NDL', '/NP')
					if ($File) {
						$arguments += $File
						$sourceItem = [IO.Path]::Combine($Source, $File)
						$destinationItem = [IO.Path]::Combine($Destination, $File)
					}
					else {
						$arguments += '/E'
					}
					if ($ExcludePlaceholder) { $arguments += '/XF', '.gitkeep' }

					$copyDescription = "$($result.Step) from '$sourceItem' to '$destinationItem'."
					Write-Information -Tags 'FFU.CopyOperation' -InformationAction Continue -MessageData "Disk $($Target.Number): Started - $copyDescription"
					$PSNativeCommandUseErrorActionPreference = $false
					$output = & $RobocopyPath @arguments 2>&1
					if ($LASTEXITCODE -ge 8) {
						throw "Robocopy failed from '$Source' to '$Destination' (exit code $LASTEXITCODE). $($output -join ' ')"
					}
					if ($File -and -not [IO.File]::Exists($destinationItem)) {
						throw "Robocopy did not create '$File' in '$Destination'."
					}
					Write-Information -Tags 'FFU.CopyOperation' -InformationAction Continue -MessageData "Disk $($Target.Number): Completed - $copyDescription"
				}

				$result = [pscustomobject]@{
					DiskNumber = $Target.Number
					Model = $Target.Model
					UniqueId = $Target.UniqueId
					Status = 'Failed'
					Step = 'Verify disk identity and capacity'
					Error = $null
				}
				try {
					$disk = Assert-CreatorDisk -Target $Target -ProtectedDiskNumbers $ProtectedDiskNumbers -DeployBytes $Payload.Bytes
					$result.Step = 'Erase and partition disk'
					if ($disk.PartitionStyle -ne 'RAW') {
						Clear-Disk -InputObject $disk -RemoveData -RemoveOEM -Confirm:$false -ErrorAction Stop | Out-Null
						$disk = Assert-CreatorDisk -Target $Target -ProtectedDiskNumbers $ProtectedDiskNumbers -DeployBytes $Payload.Bytes
					}
					if ($disk.PartitionStyle -eq 'RAW') {
						$disk = Initialize-Disk -InputObject $disk -PartitionStyle MBR -PassThru -Confirm:$false -ErrorAction Stop
					}
					elseif ($disk.PartitionStyle -ne 'MBR') {
						Set-Disk -InputObject $disk -PartitionStyle MBR -ErrorAction Stop | Out-Null
					}
					$bootPartition = New-Partition -InputObject $disk -Size 2GB -IsActive -AssignDriveLetter -ErrorAction Stop
					$deployPartition = New-Partition -InputObject $disk -UseMaximumSize -AssignDriveLetter -ErrorAction Stop
					$result.Step = 'Format partitions'
					$boot = Format-Volume -Partition $bootPartition -FileSystem FAT32 -AllocationUnitSize 4KB -NewFileSystemLabel 'TempBoot' -Confirm:$false -ErrorAction Stop
					$deploy = Format-Volume -Partition $deployPartition -FileSystem NTFS -AllocationUnitSize 4KB -NewFileSystemLabel 'TempDeploy' -Confirm:$false -ErrorAction Stop
					if ($boot.SizeRemaining -lt $BootBytes -or $deploy.SizeRemaining -lt $Payload.Bytes) {
						throw 'The formatted partitions do not have enough free space for the selected content.'
					}
					$bootRoot = Get-CreatorVolumeRoot -Volume $boot
					$deployRoot = Get-CreatorVolumeRoot -Volume $deploy
					if ($bootRoot -eq $deployRoot) { throw 'The Boot and Deploy partitions have the same mount path.' }

					$result.Step = 'Copy WinPE boot files'
					Copy-CreatorFiles -Source $BootSource -Destination $bootRoot
					$result.Step = 'Create Drivers directory'
					$null = [IO.Directory]::CreateDirectory([IO.Path]::Combine($deployRoot, 'Drivers'))
					foreach ($copy in $Payload.Copies) {
						$result.Step = "Copy $($copy.ContentName)"
						$destination = [IO.Path]::Combine($deployRoot, $copy.Destination)
						if ($copy.IsDirectory) {
							Copy-CreatorFiles -Source $copy.Source -Destination $destination -ExcludePlaceholder:$copy.ExcludePlaceholder
						}
						else {
							Copy-CreatorFiles -Source ([IO.Path]::GetDirectoryName($copy.Source)) -Destination $destination -File ([IO.Path]::GetFileName($copy.Source))
						}
					}
					foreach ($relativePath in $Payload.GeneratedFiles.Keys) {
						$result.Step = "Write $([IO.Path]::GetFileName($relativePath))"
						$destination = [IO.Path]::Combine($deployRoot, $relativePath)
						$fileDescription = "$($result.Step) to '$destination'."
						Write-Information -Tags 'FFU.CopyOperation' -InformationAction Continue -MessageData "Disk $($Target.Number): Started - $fileDescription"
						$null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($destination))
						[IO.File]::WriteAllBytes($destination, $Payload.GeneratedFiles[$relativePath])
						Write-Information -Tags 'FFU.CopyOperation' -InformationAction Continue -MessageData "Disk $($Target.Number): Completed - $fileDescription"
					}

					$result.Step = 'Label completed volumes'
					Set-Volume -InputObject $boot -NewFileSystemLabel 'Boot' -ErrorAction Stop | Out-Null
					Set-Volume -InputObject $deploy -NewFileSystemLabel 'Deploy' -ErrorAction Stop | Out-Null
					$result.Status = 'Succeeded'
					$result.Step = 'Complete'
				}
				catch {
					$result.Error = $_.Exception.Message
				}
				return $result
			}

			function Get-CreatorAutoPlayState {
				$path = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\AutoplayHandlers'
				$state = [pscustomobject]@{ Path = $path; Name = 'DisableAutoplay'; HadKey = $false; HadValue = $false; Value = $null; Kind = $null }
				if (Test-Path -LiteralPath $path -ErrorAction Stop) {
					$key = Get-Item -LiteralPath $path -ErrorAction Stop
					try {
						$state.HadKey = $true
						$state.HadValue = $key.GetValueNames() -contains $state.Name
						if ($state.HadValue) {
							$state.Kind = $key.GetValueKind($state.Name)
							$state.Value = $key.GetValue($state.Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
						}
					}
					finally { $key.Dispose() }
				}
				return $state
			}

			function Restore-CreatorAutoPlay {
				param($State)

				if ($State.HadValue) {
					New-ItemProperty -LiteralPath $State.Path -Name $State.Name -PropertyType $State.Kind -Value $State.Value -Force -Confirm:$false -ErrorAction Stop | Out-Null
				}
				elseif (Test-Path -LiteralPath $State.Path -ErrorAction Stop) {
					$key = Get-Item -LiteralPath $State.Path -ErrorAction Stop
					try { $hasValue = $key.GetValueNames() -contains $State.Name } finally { $key.Dispose() }
					if ($hasValue) { Remove-ItemProperty -LiteralPath $State.Path -Name $State.Name -Confirm:$false -ErrorAction Stop }
					if (-not $State.HadKey) {
						$key = Get-Item -LiteralPath $State.Path -ErrorAction Stop
						try { $isEmpty = $key.ValueCount -eq 0 -and $key.SubKeyCount -eq 0 } finally { $key.Dispose() }
						if ($isEmpty) { Remove-Item -LiteralPath $State.Path -Confirm:$false -ErrorAction Stop }
					}
				}
			}

			function Write-CreatorLog {
				param([string]$Path, [string]$Message, [switch]$FileOnly)

				$entry = "$((Get-Date).ToString()) $Message"
				Add-Content -LiteralPath $Path -Value $entry -Confirm:$false -ErrorAction Stop
				if (-not $FileOnly) { Write-Host $Message }
			}

			function Write-CreatorVariables {
				param([System.Collections.IDictionary]$Settings, [string]$LogPath)

				Write-CreatorLog -Path $LogPath -Message 'Logging variables' -FileOnly
				foreach ($name in ($Settings.Keys | Sort-Object)) {
					$value = $Settings[$name]
					if ($name -match '^(.+)Folder$') {
						$value = Get-CreatorAssetFolder -Settings $Settings -Asset $Matches[1]
					}

					if ($null -eq $value) {
						$value = '(not set)'
					}
					elseif ($name -eq 'DeviceNameSerialComputerNames') {
						$value = "$($value.Count) CSV line(s) supplied"
					}
					elseif ($value -is [array] -or $value -is [System.Collections.IDictionary]) {
						$value = ConvertTo-Json -InputObject $value -Depth 4 -Compress -ErrorAction Stop
					}
					Write-CreatorLog -Path $LogPath -Message "[VAR]${name}: $value" -FileOnly
				}
				Write-CreatorLog -Path $LogPath -Message 'End logging variables' -FileOnly
			}

			function Invoke-CreatorWrite {
				param([System.Collections.IDictionary]$Settings, [array]$Targets, $Payload, [uint32[]]$ProtectedDiskNumbers, [string]$LogPath)

				if (Test-Path -LiteralPath $LogPath -PathType Leaf -ErrorAction Stop) {
					Remove-Item -LiteralPath $LogPath -Force -Confirm:$false -ErrorAction Stop
				}

				$activity = 'Create FFU deployment USB drives'
				$ownedImage = $null
				$autoPlayState = $null
				$failures = [Collections.Generic.List[string]]::new()
				try {
					Write-CreatorLog -Path $LogPath -Message '=== Starting USB media creation ===' -FileOnly
					Write-CreatorVariables -Settings $Settings -LogPath $LogPath
					$robocopyPath = (Get-Command robocopy.exe -CommandType Application -ErrorAction Stop).Source
					Write-CreatorLog -Path $LogPath -Message "Deploy ISO: $($Settings.DeployISOPath)"
					foreach ($copy in $Payload.Copies) {
						Write-CreatorLog -Path $LogPath -Message "$($copy.ContentName): $($copy.Source)"
					}
					foreach ($path in $Payload.GeneratedFiles.Keys) {
						Write-CreatorLog -Path $LogPath -Message "Prepared file: $([IO.Path]::GetFileName($path))"
					}
					foreach ($target in $Targets) {
						Write-CreatorLog -Path $LogPath -Message "Selected disk $($target.Number): $($target.Model) ($($target.SizeGiB) GiB; $($target.UniqueId))"
					}

					$image = Get-DiskImage -ImagePath $Settings.DeployISOPath -ErrorAction Stop
					if (-not $image.Attached) {
						$ownedImage = Mount-DiskImage -ImagePath $Settings.DeployISOPath -PassThru -Confirm:$false -ErrorAction Stop
						$image = $ownedImage
					}
					$bootSource = Get-CreatorVolumeRoot -Volume (Get-Volume -DiskImage $image -ErrorAction Stop)
					$efiFiles = if ($Settings.CopyUnattend) {
						if ($Settings.WindowsArch -eq 'arm64') { 'bootaa64.efi' } else { 'bootx64.efi' }
					} else {
						'bootx64.efi', 'bootaa64.efi'
					}
					$bootWim = Get-Item -LiteralPath ([IO.Path]::Combine($bootSource, 'sources\boot.wim')) -ErrorAction Stop
					$bootloaders = @(foreach ($file in $efiFiles) {
						$path = [IO.Path]::Combine($bootSource, "EFI\Boot\$file")
						if (Test-Path -LiteralPath $path -PathType Leaf -ErrorAction Stop) {
							Get-Item -LiteralPath $path -ErrorAction Stop | Where-Object Length -gt 0
						}
					})
					if ($bootWim.PSIsContainer -or $bootWim.Length -le 0 -or $bootloaders.Count -eq 0) {
						throw 'The deploy ISO must contain sources\boot.wim and a WinPE EFI loader (matching WindowsArch if CopyUnattend is enabled).'
					}
					$bootBytes = Get-CreatorCopyBytes -Source (Get-Item -LiteralPath $bootSource -Force -ErrorAction Stop)
					if ($bootBytes -gt (2GB - 16MB)) { throw 'The WinPE files will not fit in the 2 GiB Boot partition.' }
					foreach ($target in $Targets) {
						$null = Assert-CreatorDisk -Target $target -ProtectedDiskNumbers $ProtectedDiskNumbers -DeployBytes $Payload.Bytes
					}

					if ($Settings.DisableAutoPlay) {
						$autoPlayState = Get-CreatorAutoPlayState
						if (-not $autoPlayState.HadKey) { New-Item -Path $autoPlayState.Path -Force -Confirm:$false -ErrorAction Stop | Out-Null }
						New-ItemProperty -LiteralPath $autoPlayState.Path -Name $autoPlayState.Name -PropertyType DWord -Value 1 -Force -Confirm:$false -ErrorAction Stop | Out-Null
					}

					$throttle = if ($Settings.MaxUSBDrives -eq 0) { $Targets.Count } else { [math]::Min($Settings.MaxUSBDrives, $Targets.Count) }
					Write-CreatorLog -Path $LogPath -Message "Building $($Targets.Count) disk(s) in parallel with maxdrives set to $($Settings.MaxUSBDrives)"
					Write-Progress -Activity $activity -Status 'Preparing selected disks' -PercentComplete 0
					$completed = 0
					$copyLogError = $null

					# Parallel runspaces need local script blocks, not script blocks bound to this runspace.
					$getDiskIssue = ${function:Get-CreatorDiskIssue}.ToString()
					$assertDisk = ${function:Assert-CreatorDisk}.ToString()
					$getVolumeRoot = ${function:Get-CreatorVolumeRoot}.ToString()
					$writeDisk = ${function:Write-CreatorDisk}.ToString()
					$results = @($Targets | ForEach-Object -ThrottleLimit $throttle -Parallel {
						${function:Get-CreatorDiskIssue} = [scriptblock]::Create($using:getDiskIssue)
						${function:Assert-CreatorDisk} = [scriptblock]::Create($using:assertDisk)
						${function:Get-CreatorVolumeRoot} = [scriptblock]::Create($using:getVolumeRoot)
						& ([scriptblock]::Create($using:writeDisk)) -Target $_ -Payload $using:Payload -BootSource $using:bootSource `
							-BootBytes $using:bootBytes -ProtectedDiskNumbers $using:ProtectedDiskNumbers -RobocopyPath $using:robocopyPath
					} 6>&1 | ForEach-Object {
						if ($_ -is [System.Management.Automation.InformationRecord]) {
							if ($_.Tags -notcontains 'FFU.CopyOperation') {
								Write-Information -MessageData $_.MessageData -Tags $_.Tags
							}
							elseif ($null -eq $copyLogError) {
								try { Write-CreatorLog -Path $LogPath -Message $_.MessageData }
								catch { $copyLogError = $_.Exception.Message }
							}
							return
						}
						$completed++
						Write-Progress -Activity $activity -Status "Finished $completed of $($Targets.Count) disk(s)" -PercentComplete (100 * $completed / $Targets.Count)
						$_
					})
					if ($null -ne $copyLogError) { $failures.Add("Could not log copy operations: $copyLogError") }
					foreach ($result in $results) {
						$message = "Disk $($result.DiskNumber): $($result.Status) - $($result.Step)"
						if ($result.Status -eq 'Failed') {
							$failures.Add("${message}: $($result.Error)")
						}
						elseif ($null -eq $copyLogError) {
							Write-CreatorLog -Path $LogPath -Message $message -FileOnly
						}
					}
					if ($results.Count -ne $Targets.Count) { $failures.Add('One or more disk workers did not return a result.') }
				}
				catch {
					$failures.Add($_.Exception.Message)
				}
				finally {
					if ($null -ne $autoPlayState) {
						try { Restore-CreatorAutoPlay -State $autoPlayState }
						catch { $failures.Add("Could not restore AutoPlay: $($_.Exception.Message)") }
					}
					if ($null -ne $ownedImage) {
						try { Dismount-DiskImage -InputObject $ownedImage -Confirm:$false -ErrorAction Stop | Out-Null }
						catch { $failures.Add("Could not dismount '$($Settings.DeployISOPath)': $($_.Exception.Message)") }
					}
					Write-Progress -Activity $activity -Completed
				}
				if ($failures.Count) {
					$message = $failures -join [Environment]::NewLine
					try { Write-CreatorLog -Path $LogPath -Message $message -FileOnly }
					catch { Write-Warning "Could not log failure details: $($_.Exception.Message)" }
					throw "USB media creation failed. Log: $LogPath`n$message"
				}
				Write-Host "Created $($Targets.Count) FFU deployment USB drive(s)."
			}

function Get-CreatorPayload {
	param([System.Collections.IDictionary]$Settings)

	$generatedFiles = [ordered]@{}
	$unattendSources = @()
	if ($Settings.CopyUnattend) {
		$unattendSources = @(Add-CreatorUnattendPayload -Settings $Settings -GeneratedFiles $generatedFiles)
	}
	elseif ($Settings.DeviceNamingMode -notin 'Legacy', 'None') {
		throw "DeviceNamingMode $($Settings.DeviceNamingMode) requires CopyUnattend."
	}

	$copies = @(
		if ($Settings.CopyFFU) {
			$ffuFolder = Get-CreatorAssetFolder -Settings $Settings -Asset 'FFU'
			$files = @(if ($null -ne $Settings.FFUFiles) {
				foreach ($path in ($Settings.FFUFiles | Sort-Object -Unique)) {
					Get-Item -LiteralPath $path -Force -ErrorAction Stop
				}
			}
			elseif (Test-Path -LiteralPath $ffuFolder -PathType Container -ErrorAction Stop) {
				Get-ChildItem -LiteralPath $ffuFolder -Filter '*.ffu' -File -Recurse -ErrorAction Stop
			})
			if ($files.Count -eq 0) {
				throw "No FFU files selected or found in '$ffuFolder'. Supply FFU files or explicitly set CopyFFU to false for boot-only media."
			}
			$names = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
			foreach ($file in $files) {
				if ($file.PSIsContainer -or $file.Extension -ne '.ffu' -or $file.Length -eq 0) {
					throw "Expected a nonempty .ffu file: '$($file.FullName)'."
				}
				if (-not $names.Add($file.Name)) {
					throw "Multiple selected FFUs would copy to '$($file.Name)' in the Deploy root."
				}
				New-CreatorCopy -Source $file -ContentName 'FFU'
			}
		}
		if ($Settings.CopyDrivers) {
			Get-CreatorDriverCopies -Settings $Settings -GeneratedFiles $generatedFiles
		}
		foreach ($optional in @(@{ Name = 'PPKG'; Filter = '*.ppkg' }, @{ Name = 'Autopilot'; Filter = '*.json' })) {
			$name = $optional.Name
			if (-not $Settings["Copy$name"]) { continue }
			$path = Get-CreatorAssetFolder -Settings $Settings -Asset $name
			if (-not (Test-Path -LiteralPath $path -PathType Container -ErrorAction Stop) -or
				-not (Get-ChildItem -LiteralPath $path -Filter $optional.Filter -File -ErrorAction Stop | Where-Object Length -gt 0 | Select-Object -First 1)) {
				throw "Expected at least one nonempty $($optional.Filter) file at the root of '$path'."
			}
			New-CreatorCopy -Source (Get-Item -LiteralPath $path -Force -ErrorAction Stop) -ContentName $name -Destination $name
		}
	)

	$bytes = 0L
	foreach ($copy in $copies) { $bytes += $copy.Bytes }
	foreach ($content in $generatedFiles.Values) { $bytes += $content.Length + 8KB }
	return [pscustomobject]@{
		Copies = $copies
		GeneratedFiles = $generatedFiles
		Bytes = $bytes
		SourcePaths = @($copies.Source) + $unattendSources
	}
}

if (-not $IsWindows) { throw 'USB Imaging Tool Creator requires Windows.' }
			$workingDirectory = (Get-Location -PSProvider FileSystem).ProviderPath
			$cliSelectors = @(
				if ($PSBoundParameters.ContainsKey('USBDriveList')) { 'USBDriveList' }
				if ($PSBoundParameters.ContainsKey('USBDriveNumbers')) { 'USBDriveNumbers' }
				if ($AllUSBDrives) { 'AllUSBDrives' }
			)
			if ($cliSelectors.Count -gt 1) { throw 'Use only one of USBDriveList, USBDriveNumbers, or AllUSBDrives.' }
			$selector = $cliSelectors | Select-Object -First 1
			if ($selector -eq 'USBDriveNumbers' -and -not $USBDriveNumbers.Count) { throw 'USBDriveNumbers must select at least one disk.' }

			$defaults = [ordered]@{
				DeployISOPath = $null
				StagingRoot = $PSScriptRoot
				FFUFolder = $null
				DriversFolder = $null
				PPKGFolder = $null
				UnattendFolder = $null
				AutopilotFolder = $null
				CopyFFU = $CopyFFU
				FFUFiles = $null
				CopyDrivers = $CopyDrivers
				DriverModels = $null
				CopyPPKG = $CopyPPKG
				CopyAutopilot = $CopyAutopilot
				CopyUnattend = $CopyUnattend
				WindowsArch = $WindowsArch
				UnattendX64FilePath = $null
				UnattendArm64FilePath = $null
				DeviceNamingMode = $DeviceNamingMode
				DeviceNameTemplate = $null
				DeviceNamePrefixes = $null
				DeviceNamePrefixesPath = $null
				DeviceNameSerialComputerNames = $null
				DeviceNameSerialComputerNamesPath = $null
				USBDriveList = $null
				AllowExternalHardDiskMedia = $AllowExternalHardDiskMedia
				MaxUSBDrives = $MaxUSBDrives
				DisableAutoPlay = [bool]$DisableAutoPlay
			}
			$settings = Get-CreatorSettings -Defaults $defaults -Options $PSBoundParameters -Parameters $MyInvocation.MyCommand.Parameters `
				-WorkingDirectory $workingDirectory -Selector $selector

			if ($PSBoundParameters.ContainsKey('ExportConfigFile')) {
				if ($selector -eq 'USBDriveNumbers') { throw 'Cannot export session disk numbers. Use a USBDriveList with model names and UniqueIds instead.' }
				$exportPath = Resolve-CreatorPath -Path $ExportConfigFile -BasePath $workingDirectory
				if ([IO.Path]::GetExtension($exportPath) -ne '.json') { throw 'ExportConfigFile must end in .json.' }
				if ($WhatIfPreference -or $PSBoundParameters.Confirm -or (Test-Path -LiteralPath $exportPath -ErrorAction Stop)) {
					if (-not $PSCmdlet.ShouldProcess($exportPath, 'Save USB Imaging Tool Creator configuration')) { return }
				}
				$exportSettings = [ordered]@{}
				foreach ($key in $settings.Keys) {
					if ($null -ne $settings[$key]) { $exportSettings[$key] = $settings[$key] }
				}
				$exportSettings | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $exportPath -Encoding utf8 -Confirm:$false -ErrorAction Stop
				Write-Host "Saved configuration: $exportPath"
				return
			}

			if (-not $settings.DeployISOPath -or [IO.Path]::GetExtension($settings.DeployISOPath) -ne '.iso' -or
				-not (Test-Path -LiteralPath $settings.DeployISOPath -PathType Leaf -ErrorAction Stop)) {
				throw 'Specify an existing WinPE deploy .iso file with DeployISOPath or ConfigFile.'
			}
			if (-not $selector -and $settings.USBDriveList) { $selector = 'USBDriveList' }
			if (-not $WhatIfPreference -and -not $selector -and $ConfirmPreference -eq 'None') {
				throw 'An explicit USBDriveList, USBDriveNumbers, or AllUSBDrives selection is required when confirmation is disabled.'
			}

			$payload = Get-CreatorPayload -Settings $settings
			$logDirectory = $PSScriptRoot
			$sourcePaths = @($settings.DeployISOPath, $PSCommandPath, $logDirectory) + $payload.SourcePaths
			if ($ConfigFile) { $sourcePaths += Resolve-CreatorPath -Path $ConfigFile -BasePath $workingDirectory }
			$protectedDiskNumbers = @(Get-CreatorSourceDiskNumbers -Paths $sourcePaths | Sort-Object -Unique)
			$targets = @(Get-CreatorTarget -Settings $settings -Selector $selector -DiskNumbers $USBDriveNumbers `
				-ProtectedDiskNumbers $protectedDiskNumbers -Preview:$WhatIfPreference)
			if ($targets.Count -eq 0) {
				Write-Host 'USB disk selection cancelled.'
				return
			}
			foreach ($target in $targets) {
				$null = Assert-CreatorDisk -Target $target -ProtectedDiskNumbers $protectedDiskNumbers -DeployBytes $payload.Bytes
			}

			if ($WhatIfPreference) {
				Write-Host "Deploy ISO: $($settings.DeployISOPath)"
				foreach ($copy in $payload.Copies) { Write-Host "$($copy.ContentName): $($copy.Source)" }
				foreach ($path in $payload.GeneratedFiles.Keys) { Write-Host "Prepared file: $([IO.Path]::GetFileName($path))" }
				$targets | Format-Table Number, Model, SizeGiB, Media, UniqueId -AutoSize | Out-Host
			}
			if (-not $settings.CopyFFU) { Write-Host 'Boot-only media: no FFU images will be copied.' }
			$diskSummary = @(
				"ERASE all data and create FFU deployment media on $($targets.Count) USB drive(s):"
				foreach ($target in $targets) {
					"  Disk $($target.Number) ($($target.Model), $($target.SizeGiB) GiB, $($target.Media))"
				}
			) -join [Environment]::NewLine
			if (-not $PSCmdlet.ShouldProcess($diskSummary, $diskSummary, 'Confirm USB drive erasure')) { return }

			$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
			try {
				if (-not ([Security.Principal.WindowsPrincipal]::new($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
					throw 'Run USB Imaging Tool Creator from an elevated PowerShell session to create USB drives.'
				}
			}
			finally { $identity.Dispose() }

			$protectedDiskNumbers = @(Get-CreatorSourceDiskNumbers -Paths $sourcePaths | Sort-Object -Unique)
			$logPath = [IO.Path]::Combine($logDirectory, 'USBImagingToolCreator.log')
			Write-Host "Log: $logPath"
			Invoke-CreatorWrite -Settings $settings -Targets $targets -Payload $payload -ProtectedDiskNumbers $protectedDiskNumbers -LogPath $logPath
