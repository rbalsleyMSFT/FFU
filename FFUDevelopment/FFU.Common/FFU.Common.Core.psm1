<#
.SYNOPSIS
    Provides core, shared functions for logging, process execution, and resilient file transfers used across the FFU project.
.DESCRIPTION
    This module is a central component of the FFU project, offering a set of robust, reusable functions. 
    It includes a centralized logging mechanism (WriteLog), a wrapper for running external processes with error handling (Invoke-Process), 
    a retry-aware BITS transfer function for reliable downloads (Start-BitsTransferWithRetry), and a progress reporting helper. 
    This module is designed to be imported by other scripts and modules within the project to ensure consistent behavior for common tasks.
#>
# Script-scoped variable for the log file path
$script:CommonCoreLogFilePath = $null
# Mutex for log file access
$script:commonCoreLogMutexName = "Global\FFUCommonCoreLogMutex" # Unique name
$script:commonCoreLogMutex = New-Object System.Threading.Mutex($false, $script:commonCoreLogMutexName)
$script:BitsTransferPriority = 'Normal'
if (-not [string]::IsNullOrWhiteSpace($env:FFU_BITS_PRIORITY)) {
    $script:BitsTransferPriority = $env:FFU_BITS_PRIORITY
}

# Function to set the log file path for this module
function Set-CommonCoreLogPath {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )
    $script:CommonCoreLogFilePath = $Path
    if (-not [string]::IsNullOrWhiteSpace($script:CommonCoreLogFilePath)) {
        # This initial WriteLog confirms the path is set and the logger is working.
        WriteLog "CommonCoreLogPath set to: $script:CommonCoreLogFilePath"
    }
    else {
        # This Write-Warning will appear on console if path is bad, but won't go to log file yet.
        Write-Warning "Set-CommonCoreLogPath called with an empty or null path."
    }
}
        
function Set-BitsTransferPriority {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet('Foreground', 'High', 'Normal', 'Low')]
        [string]$Priority
    )
    $script:BitsTransferPriority = $Priority
    try {
        Set-Item -Path Env:FFU_BITS_PRIORITY -Value $Priority -ErrorAction Stop
    }
    catch {
        WriteLog "Failed to set FFU_BITS_PRIORITY environment variable: $($_.Exception.Message)"
    }
    WriteLog "BITS transfer priority set to $Priority."
}
        
# Centralized WriteLog function
function WriteLog {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$LogText,
		[switch]$ThrowOnError
    )

    # Check if the log file path has been set
    if ([string]::IsNullOrWhiteSpace($script:CommonCoreLogFilePath)) {
		if ($ThrowOnError) { throw "CommonCoreLogFilePath not set. Message: $LogText" }
        Write-Warning "CommonCoreLogFilePath not set. Message: $LogText"
        return
    }

    $logEntry = "$((Get-Date).ToString()) $LogText"
    $streamWriter = $null

    try {
        $script:commonCoreLogMutex.WaitOne() | Out-Null
        # Ensure directory exists before writing
        $logDir = Split-Path -Path $script:CommonCoreLogFilePath -Parent
        if (-not (Test-Path -Path $logDir -PathType Container)) {
            New-Item -Path $logDir -ItemType Directory -Force -ErrorAction SilentlyContinue | Out-Null
        }
        $streamWriter = New-Object System.IO.StreamWriter($script:CommonCoreLogFilePath, $true, [System.Text.Encoding]::UTF8)
        $streamWriter.WriteLine($logEntry)

        Write-Verbose $LogText
    }
    catch {
        # Use Write-Host for console visibility as Write-Warning might also try to log
        Write-Host "WARNING: Error writing to log file '$($script:CommonCoreLogFilePath)': $($_.Exception.Message)" -ForegroundColor Yellow
		if ($ThrowOnError) { throw }
    }
    finally {
        if ($null -ne $streamWriter) {
            $streamWriter.Dispose()
        }
        $script:commonCoreLogMutex.ReleaseMutex()
    }
}

function Invoke-Process {
    [CmdletBinding(SupportsShouldProcess)]
    param
    (
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$FilePath,

        [Parameter()]
        [ValidateNotNullOrEmpty()]
        [string[]]$ArgumentList,

        [Parameter()]
        [ValidateNotNullOrEmpty()]
        [bool]$Wait = $true,

		[Parameter()]
		[switch]$CheckExitCode,

		[Parameter()]
		[ValidateNotNullOrEmpty()]
		[int[]]$SuccessExitCodes = @(0)
    )

    $ErrorActionPreference = 'Stop'

	if ($CheckExitCode -and -not $Wait) {
		throw 'CheckExitCode requires a waited process.'
	}

    try {
        $stdOutTempFile = "$env:TEMP\$((New-Guid).Guid)"
        $stdErrTempFile = "$env:TEMP\$((New-Guid).Guid)"

        $startProcessParams = @{
            FilePath               = $FilePath
            ArgumentList           = $ArgumentList
            RedirectStandardError  = $stdErrTempFile
            RedirectStandardOutput = $stdOutTempFile
            Wait                   = $($Wait);
            PassThru               = $true;
            NoNewWindow            = $true;
        }
        if ($PSCmdlet.ShouldProcess("Process [$($FilePath)]", "Run with args: [$($ArgumentList)]")) {
            $cmd = Start-Process @startProcessParams
            $cmdOutput = Get-Content -Path $stdOutTempFile -Raw
            $cmdError = Get-Content -Path $stdErrTempFile -Raw
			if ($CheckExitCode) {
				if ($null -eq $cmd -or $null -eq $cmd.ExitCode) {
					throw "Process result is unavailable for '$FilePath'."
				}
				WriteLog "Process '$FilePath' exited with code $($cmd.ExitCode)."
				if ($cmd.ExitCode -notin $SuccessExitCodes) {
					$details = @($cmdError, $cmdOutput) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
					$processException = [System.Exception]::new("Process exited with code $($cmd.ExitCode): $FilePath`n$($details -join [Environment]::NewLine)")
					$processException.Data['ExitCode'] = $cmd.ExitCode
					throw $processException
				}
			}
            if (-not $CheckExitCode -and $cmd.ExitCode -ne 0 -and $wait -eq $true) {
                if ($cmdError) {
                    throw $cmdError.Trim()
                }
                if ($cmdOutput) {
                    throw $cmdOutput.Trim()
                }
            }
            else {
                if ([string]::IsNullOrEmpty($cmdOutput) -eq $false) {
                    WriteLog $cmdOutput
                }
            }
        }
    }
    catch {
        #$PSCmdlet.ThrowTerminatingError($_)
        WriteLog $_
        # Write-Host "Script failed - $Logfile for more info"
        throw $_

    }
    finally {
        Remove-Item -Path $stdOutTempFile, $stdErrTempFile -Force -ErrorAction Ignore
    }
    return $cmd
}

function Get-RunManifestPathForDownloadTarget {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Destination
    )

    try {
        $currentPath = Split-Path -Path $Destination -Parent
        if ([string]::IsNullOrWhiteSpace($currentPath)) { return $null }

        while ($currentPath) {
            $manifestPath = Join-Path -Path $currentPath -ChildPath '.session\currentRun.json'
            if (Test-Path -LiteralPath $manifestPath -PathType Leaf) {
                return $manifestPath
            }

            $parentPath = Split-Path -Path $currentPath -Parent
            if ([string]::IsNullOrWhiteSpace($parentPath) -or $parentPath -eq $currentPath) {
                break
            }
            $currentPath = $parentPath
        }
    }
    catch {
        WriteLog "Get-RunManifestPathForDownloadTarget failed for '$Destination': $($_.Exception.Message)"
    }

    return $null
}

function Register-CurrentRunDownloadTarget {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Destination,
		[string]$ManifestPath,
		[string[]]$AdditionalDestinations,
		[string]$ExpectedRunStartUtc
    )

    if ([string]::IsNullOrWhiteSpace($Destination)) { return }

	$explicitManifest = $PSBoundParameters.ContainsKey('ManifestPath')
	if (-not $explicitManifest) { $ManifestPath = Get-RunManifestPathForDownloadTarget -Destination $Destination }
    if ([string]::IsNullOrWhiteSpace($manifestPath)) { return }

    $mutexName = 'Global\FFUCurrentRunDownloadTargetsMutex'
    $mutex = New-Object System.Threading.Mutex($false, $mutexName)
	$locked = $false

    try {
		try { $locked = $mutex.WaitOne() }
		catch [Threading.AbandonedMutexException] {
			$locked = $true
			WriteLog 'Recovered an abandoned current-run download manifest lock.'
		}

        $manifest = Get-Content -LiteralPath $manifestPath -Raw -ErrorAction Stop | ConvertFrom-Json -DateKind String -ErrorAction Stop
		if ($null -eq $manifest) {
			if ($explicitManifest) { throw "Current-run download manifest is empty: $manifestPath" }
			return
		}
		if ($PSBoundParameters.ContainsKey('ExpectedRunStartUtc') -and $manifest.RunStartUtc -ne $ExpectedRunStartUtc) {
			throw 'Driver operation does not belong to the current build-run manifest.'
		}

        if ($null -eq $manifest.PSObject.Properties['DownloadTargets']) {
            Add-Member -InputObject $manifest -MemberType NoteProperty -Name DownloadTargets -Value @()
        }

        $downloadTargets = @($manifest.DownloadTargets)
		$changed = $false
		foreach ($target in @($Destination) + @($AdditionalDestinations)) {
			if (-not [string]::IsNullOrWhiteSpace($target) -and $target -notin $downloadTargets) {
				$downloadTargets += $target
				$changed = $true
				WriteLog "Registered current-run download target: $target"
			}
        }
		if ($changed) {
			$manifest.DownloadTargets = $downloadTargets
			$manifest | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $manifestPath -Encoding UTF8 -ErrorAction Stop
		}
    }
    catch {
        WriteLog "Register-CurrentRunDownloadTarget failed for '$Destination': $($_.Exception.Message)"
		if ($explicitManifest) { throw }
    }
    finally {
		if ($locked) { $mutex.ReleaseMutex() }
        $mutex.Dispose()
    }
}

# Function to download a file using BITS with retry and error handling
function Start-BitsTransferWithRetry {
    param (
        [Parameter(Mandatory = $true)]
        [string]$Source,
        [Parameter(Mandatory = $true)]
        [string]$Destination,
        [int]$Retries = 3,
        [ValidateSet('Foreground','High','Normal','Low')]
        [string]$Priority
    )

    if ([string]::IsNullOrWhiteSpace($Priority)) {
        if (-not [string]::IsNullOrWhiteSpace($env:FFU_BITS_PRIORITY)) {
            $Priority = $env:FFU_BITS_PRIORITY
        }
        elseif (-not [string]::IsNullOrWhiteSpace($script:BitsTransferPriority)) {
            $Priority = $script:BitsTransferPriority
        }
        else {
            $Priority = 'Normal'
        }
    }

    # Register destination so cancel cleanup can remove this run's downloaded files
    # even when file timestamps are inherited from the source.
    Register-CurrentRunDownloadTarget -Destination $Destination

    $attempt = 0
    $lastError = $null
    $notLoggedOnHResult = [int]0x800704dd
    $fallbackTriggered = $false

    while ($attempt -lt $Retries -and -not $fallbackTriggered) {
        $OriginalVerbosePreference = $VerbosePreference
        $OriginalProgressPreference = $ProgressPreference
        try {
            $VerbosePreference = 'SilentlyContinue'
            $ProgressPreference = 'SilentlyContinue'

            Start-BitsTransfer -Source $Source -Destination $Destination -Priority $Priority -ErrorAction Stop
            
            $ProgressPreference = $OriginalProgressPreference
            $VerbosePreference = $OriginalVerbosePreference
            WriteLog "Successfully transferred $Source to $Destination."
            return
        }
        catch {
            $lastError = $_
            $attempt++
            $errorMessage = $lastError.Exception.Message
            WriteLog "Attempt $attempt of $Retries failed to download $Source. Error: $errorMessage."
            $hResult = $null
            if ($null -ne $lastError.Exception) {
                $hResult = $lastError.Exception.HResult
            }
            $needsHttpFallback = $false
            if ($hResult -eq $notLoggedOnHResult) {
                $needsHttpFallback = $true
            }
            elseif ($errorMessage -match '0x800704DD' -or $errorMessage -match 'not.*logged on to the network') {
                $needsHttpFallback = $true
            }
            if ($needsHttpFallback) {
                WriteLog "BITS cannot download $Source because the current session is not logged on to the network. Falling back to Invoke-WebRequest."
                $fallbackTriggered = $true
                break
            }
            Start-Sleep -Seconds (1 * $attempt)
        }
        finally {
            if (Get-Variable -Name 'OriginalProgressPreference' -ErrorAction SilentlyContinue) {
                $ProgressPreference = $OriginalProgressPreference
            }
            if (Get-Variable -Name 'OriginalVerbosePreference' -ErrorAction SilentlyContinue) {
                $VerbosePreference = $OriginalVerbosePreference
            }
        }
    }

    if ($fallbackTriggered) {
        $remainingAttempts = $Retries - $attempt
        if ($remainingAttempts -lt 1) {
            $remainingAttempts = 1
        }
        $httpAttempt = 0
        while ($httpAttempt -lt $remainingAttempts) {
            $httpAttempt++
            $OriginalVerbosePreference = $VerbosePreference
            $OriginalProgressPreference = $ProgressPreference
            try {
                $VerbosePreference = 'SilentlyContinue'
                $ProgressPreference = 'SilentlyContinue'
                Invoke-WebRequest -Uri $Source -OutFile $Destination -ErrorAction Stop
                $ProgressPreference = $OriginalProgressPreference
                $VerbosePreference = $OriginalVerbosePreference
                WriteLog "Successfully transferred $Source to $Destination via HTTP fallback."
                return
            }
            catch {
                $lastError = $_
                WriteLog "HTTP fallback attempt $httpAttempt of $remainingAttempts failed to download $Source. Error: $($lastError.Exception.Message)."
                Start-Sleep -Seconds (1 * $httpAttempt)
            }
            finally {
                if (Get-Variable -Name 'OriginalProgressPreference' -ErrorAction SilentlyContinue) {
                    $ProgressPreference = $OriginalProgressPreference
                }
                if (Get-Variable -Name 'OriginalVerbosePreference' -ErrorAction SilentlyContinue) {
                    $VerbosePreference = $OriginalVerbosePreference
                }
            }
        }
    }

    WriteLog "Failed to download $Source after $Retries attempts. Last Error: $($lastError.Exception.Message)"
    throw $lastError
}
    
function Set-Progress {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [int]$Percentage,
        [Parameter(Mandatory)]
        [string]$Message
    )
    WriteLog "[PROGRESS] $Percentage | $Message"
}
    
function Test-FFUOfficeXmlSilentDisplay {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    $issues = [System.Collections.Generic.List[string]]::new()
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        $issues.Add("Office XML file not found: $Path")
        return [PSCustomObject]@{ IsValidXml = $false; IsSilent = $false; HasDisplayElement = $false; Level = $null; AcceptEULA = $null; Issues = $issues.ToArray() }
    }

    try {
        [xml]$xml = Get-Content -LiteralPath $Path -Raw -ErrorAction Stop
    }
    catch {
        $issues.Add("Invalid Office XML: $($_.Exception.Message)")
        return [PSCustomObject]@{ IsValidXml = $false; IsSilent = $false; HasDisplayElement = $false; Level = $null; AcceptEULA = $null; Issues = $issues.ToArray() }
    }

    $configNode = $xml.SelectSingleNode('/Configuration')
    if ($null -eq $configNode) {
        $issues.Add('Missing root <Configuration> element.')
        return [PSCustomObject]@{ IsValidXml = $false; IsSilent = $false; HasDisplayElement = $false; Level = $null; AcceptEULA = $null; Issues = $issues.ToArray() }
    }

    $displayNode = $configNode.SelectSingleNode('Display')
    $level = $null
    $acceptEula = $null
    if ($null -eq $displayNode) {
        $issues.Add('Missing <Display Level="None" AcceptEULA="TRUE" /> element.')
    }
    else {
        $level = $displayNode.GetAttribute('Level')
        $acceptEula = $displayNode.GetAttribute('AcceptEULA')
        if ($level -ine 'None') {
            $issues.Add("Display Level is '$level' instead of 'None' (interactive completion dialogs may appear in the build VM).")
        }
        if ($acceptEula -ine 'TRUE') {
            $issues.Add("Display AcceptEULA is '$acceptEula' instead of 'TRUE' (EULA prompt may stall unattended installation).")
        }
    }

    return [PSCustomObject]@{
        IsValidXml        = $true
        IsSilent          = ($issues.Count -eq 0)
        HasDisplayElement = ($null -ne $displayNode)
        Level             = $level
        AcceptEULA        = $acceptEula
        Issues            = $issues.ToArray()
    }
}

function Set-FFUOfficeXmlSilentDisplay {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    [xml]$xml = Get-Content -LiteralPath $Path -Raw -ErrorAction Stop
    $configNode = $xml.SelectSingleNode('/Configuration')
    if ($null -eq $configNode) {
        throw "Unable to enforce silent display: missing root <Configuration> element in '$Path'."
    }

    $displayNode = $configNode.SelectSingleNode('Display')
    if ($null -eq $displayNode) {
        $displayNode = $xml.CreateElement('Display')
        [void]$configNode.AppendChild($displayNode)
    }
    $displayNode.SetAttribute('Level', 'None')
    $displayNode.SetAttribute('AcceptEULA', 'TRUE')
    $xml.Save($Path)
    WriteLog "Enforced <Display Level=`"None`" AcceptEULA=`"TRUE`" /> in Office XML: $Path"
}

function ConvertTo-SafeName {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Name
    )
    # Replace invalid Windows filename characters (<>:"/\|?* and control chars) with a dash
    $sanitized = $Name -replace '[<>:\"/\\|?*\x00-\x1F]', '-'
    # Collapse multiple consecutive dashes
    $sanitized = $sanitized -replace '-{2,}', '-'
    # Trim leading/trailing spaces, periods, and dashes
    $sanitized = $sanitized.Trim(' ', '.', '-')
    if ([string]::IsNullOrWhiteSpace($sanitized)) {
        $sanitized = 'Unnamed'
    }
    return $sanitized
}

function Resolve-FFUPartitionSizes {
	[CmdletBinding()]
	param(
		[ValidateSet(512, 4096)][uint32]$LogicalSectorSizeBytes = 512,
		[decimal]$SystemPartitionSize = 0,
		[decimal]$MSRPartitionSize = 0
	)

	# Keep FFU's existing 512-byte default while enforcing the Windows EFI minimum for each sector size.
	$systemMinimum = if ($LogicalSectorSizeBytes -eq 4096) { 300MB } else { 200MB }
	if ($SystemPartitionSize -eq 0) {
		$SystemPartitionSize = if ($LogicalSectorSizeBytes -eq 4096) { 300MB } else { 260MB }
	}
	if ($MSRPartitionSize -eq 0) {
		$MSRPartitionSize = 16MB
	}

	foreach ($partition in @(
		@{ Name = 'System'; Size = $SystemPartitionSize; Minimum = $systemMinimum },
		@{ Name = 'MSR'; Size = $MSRPartitionSize; Minimum = 16MB }
	)) {
		if ($partition.Size -lt $partition.Minimum) {
			throw "$($partition.Name) partition size must be at least $($partition.Minimum / 1MB) MiB."
		}
		if ($partition.Size -gt [long]::MaxValue -or $partition.Size % $LogicalSectorSizeBytes -ne 0) {
			throw "$($partition.Name) partition size must be a whole multiple of $LogicalSectorSizeBytes bytes within the supported size range."
		}
	}

	return @{
		SystemPartitionSize = [uint64]$SystemPartitionSize
		MSRPartitionSize    = [uint64]$MSRPartitionSize
	}
}

function ConvertTo-FFUVMTimeoutMinutes {
	param([object]$Value)

	$minutes = 0
	if (($Value -is [string] -or $Value -is [ValueType]) -and
		[int]::TryParse(([string]$Value).Trim(), [Globalization.NumberStyles]::None, [Globalization.CultureInfo]::InvariantCulture, [ref]$minutes) -and $minutes -gt 0) {
		return $minutes
	}

	throw 'VM Timeout (VMTimeoutMinutes) must be a positive whole number of minutes.'
}

Export-ModuleMember -Function *