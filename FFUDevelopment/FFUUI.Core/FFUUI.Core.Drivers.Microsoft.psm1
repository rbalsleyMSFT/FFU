<#
.SYNOPSIS
    Provides functions for discovering, downloading, and processing Microsoft Surface device drivers.
.DESCRIPTION
    This module contains the logic specific to handling Microsoft Surface drivers for the FFU UI. It includes a function to scrape the official Microsoft support website to build a list of available Surface models and their driver download pages. It also provides a robust, parallel-capable function to download the correct driver package (MSI or ZIP) based on the selected Windows release, extract its contents, and optionally compress them into a WIM archive. The download process includes logic to handle MSI installer mutexes to prevent conflicts during parallel execution.
#>

# Function to get the list of Microsoft Surface models
function Get-MicrosoftDriversModelList {
    [CmdletBinding()]
    param(
        [hashtable]$Headers, # Pass necessary headers
        [string]$UserAgent, # Pass UserAgent
        [Parameter(Mandatory = $true)]
        [string]$DriversFolder
    )

    # Keep the UI signature unchanged while using the shared Learn-based source.
    return @(Get-SurfaceDriverModelIndex -DriversFolder $DriversFolder)
}
# Function to download and extract drivers for a specific Microsoft model (Modified for ForEach-Object -Parallel)
function Save-MicrosoftDriversTask {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [PSCustomObject]$DriverItemData, # Pass data, not the UI object
        [Parameter(Mandatory = $true)]
        [string]$DriversFolder,
        [Parameter(Mandatory = $true)]
        [int]$WindowsRelease,
        [Parameter(Mandatory = $true)]
        [hashtable]$Headers, # Pass necessary headers
        [Parameter(Mandatory = $true)]
        [string]$UserAgent, # Pass UserAgent
        [Parameter()] # Made optional
        [System.Collections.Concurrent.ConcurrentQueue[hashtable]]$ProgressQueue = $null, # Default to null
        [Parameter()]
        [bool]$CompressToWim = $false, # New parameter for compression
        [Parameter()]
        [bool]$PreserveSourceOnCompress = $false,
		[pscustomobject]$DriverOperationContext
        # REMOVED: UI-related parameters
    )
        
    $modelName = $DriverItemData.Model
    $modelLink = $DriverItemData.Link
    $make = $DriverItemData.Make
    $driverRelativePath = Join-Path -Path $make -ChildPath $modelName # Relative path for the driver folder
    $status = "Getting download link..." # Initial local status
    $success = $false
	$failedDrivers = [Collections.Generic.List[object]]::new()
    $sanitizedModelName = ConvertTo-SafeName -Name $modelName
    if ($sanitizedModelName -ne $modelName) { WriteLog "Sanitized model name: '$modelName' -> '$sanitizedModelName'" }
    $makeDriversPath = Join-Path -Path $DriversFolder -ChildPath $make
    $modelPath = Join-Path -Path $makeDriversPath -ChildPath $sanitizedModelName
    
    # Initial status update
    if ($null -ne $ProgressQueue) { Invoke-ProgressUpdate -ProgressQueue $ProgressQueue -Identifier $modelName -Status "Checking..." }
    
	$modelMutex = $null
	$modelExisted = $true
    try {
		$ignoreErrors = Get-DriverIgnoreDownloadErrors -DriverItem $DriverItemData
		$modelMutex = Get-DriverPublicationMutex -FinalPath $modelPath -Context $DriverOperationContext
		$modelExisted = Test-Path -LiteralPath $modelPath
        $existingDriver = Test-ExistingDriver -Make $make -Model $sanitizedModelName -DriversFolder $DriversFolder -Identifier $modelName -ProgressQueue $ProgressQueue
        if ($null -ne $existingDriver) {
            # Add the 'Model' property to the return object for consistency if it's not there
            if (-not $existingDriver.PSObject.Properties['Model']) {
                $existingDriver | Add-Member -MemberType NoteProperty -Name 'Model' -Value $modelName
            }

            # Special handling for existing folders that need compression
            if ($CompressToWim -and $existingDriver.Status -eq 'Already downloaded') {
                $makeDriversPath = Join-Path -Path $DriversFolder -ChildPath $make
                $wimFilePath = Join-Path -Path $makeDriversPath -ChildPath "$($modelName).wim"
                $wimRelativePath = Join-Path -Path $make -ChildPath "$($modelName).wim"
                $sourceFolderPath = Join-Path -Path $makeDriversPath -ChildPath $modelName
                WriteLog "Attempting compression of existing folder '$sourceFolderPath' to '$wimFilePath'."
                if ($null -ne $ProgressQueue) { Invoke-ProgressUpdate -ProgressQueue $ProgressQueue -Identifier $modelName -Status "Compressing existing..." }
                try {
					if (-not (Compress-DriverFolderToWim -SourceFolderPath $sourceFolderPath -DestinationWimPath $wimFilePath -WimName $modelName -WimDescription "Drivers for $modelName" `
						-PreserveSource:$PreserveSourceOnCompress -DriverOperationContext $DriverOperationContext -ErrorAction Stop)) { throw 'Driver folder compression failed. See the FFU log.' }
                    $existingDriver.Status = "Compression successful"
                    $existingDriver.DriverPath = $wimRelativePath
                    $existingDriver.Success = $true
                    WriteLog "Successfully compressed existing drivers for $modelName to $wimFilePath."
                }
                catch {
                    WriteLog "Error compressing existing drivers for $($modelName): $($_.Exception.Message)"
                    $existingDriver.Status = "Already downloaded (Compression failed)"
                    $existingDriver.Success = $false
                }
                if ($null -ne $ProgressQueue) { Invoke-ProgressUpdate -ProgressQueue $ProgressQueue -Identifier $modelName -Status $existingDriver.Status }
            }

            return $existingDriver
        }

        ### GET THE DOWNLOAD LINK
		Set-DriverModelDownloadState -ModelPath $modelPath -State Incomplete -Context $DriverOperationContext
        $status = "Getting download link..."
        if ($null -ne $ProgressQueue) { Invoke-ProgressUpdate -ProgressQueue $ProgressQueue -Identifier $modelName -Status $status }

        # Initialize Win10/Win11 link variables
        $win10Link = $null
        $win10FileName = $null
        $win11Link = $null
        $win11FileName = $null

        # Prefer cached Download Center details (Source C) to avoid unnecessary internet calls and cache rewrites
        $useCachedDownloadCenterDetails = $false
        try {
            $cache = Import-SurfaceDriverIndexCache -DriversFolder $DriversFolder
            $cachedDetails = @($cache.DownloadCenterDetails | Where-Object { $_.Link -eq $modelLink } | Select-Object -First 1)
            if ($cachedDetails.Count -gt 0 -and $cachedDetails[0].Files -and $cachedDetails[0].Files.Count -gt 0) {
                $useCachedDownloadCenterDetails = $true
                WriteLog "Surface cache: Using cached Download Center details for $modelName from $modelLink"

                foreach ($downloadFile in @($cachedDetails[0].Files)) {
                    if ($null -eq $downloadFile) { continue }
                    $currentFileName = $downloadFile.Name
                    $fileUrl = $downloadFile.Url
                    if ([string]::IsNullOrWhiteSpace($currentFileName) -or [string]::IsNullOrWhiteSpace($fileUrl)) { continue }

                    if ($currentFileName -match "Win10") {
                        $win10Link = $fileUrl
                        $win10FileName = $currentFileName
                        WriteLog "Found Win10 link (cached): $win10FileName"
                    }
                    elseif ($currentFileName -match "Win11") {
                        $win11Link = $fileUrl
                        $win11FileName = $currentFileName
                        WriteLog "Found Win11 link (cached): $win11FileName"
                    }
                }
            }
        }
        catch {
            WriteLog "Surface cache: Failed loading cached Download Center details for '$modelName'. Error: $($_.Exception.Message)"
        }

        # Cache miss: download and parse the model's Download Center page (Source C), then backfill the cache
        if (-not $useCachedDownloadCenterDetails) {
            WriteLog "Getting download page content for $modelName from $modelLink"
            $OriginalVerbosePreference = $VerbosePreference
            $VerbosePreference = 'SilentlyContinue'
            # Use passed-in UserAgent and Headers
            $downloadPageContent = Invoke-WebRequest -Uri $modelLink -UseBasicParsing -Headers $Headers -UserAgent $UserAgent
            $VerbosePreference = $OriginalVerbosePreference
            WriteLog "Complete"

            $status = "Parsing download page..."
            if ($null -ne $ProgressQueue) { Invoke-ProgressUpdate -ProgressQueue $ProgressQueue -Identifier $modelName -Status $status }
            WriteLog "Parsing download page for file"
            $scriptPattern = '<script>window.__DLCDetails__={(.*?)}<\/script>'
            $scriptMatch = [regex]::Match($downloadPageContent.Content, $scriptPattern)

            if ($scriptMatch.Success) {
                $scriptContent = $scriptMatch.Groups[1].Value
                # $downloadFilePattern = '"name":"(.*?)",.*?"url":"(.*?)"'
                $downloadFilePattern = '"name":"([^"]+\.(?:msi|zip))",[^}]*?"url":"(.*?)"'
                $downloadFileMatches = [regex]::Matches($scriptContent, $downloadFilePattern, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)

                # Iterate through all matches to find potential Win10 and Win11 links
                foreach ($downloadFile in $downloadFileMatches) {
                    $currentFileName = $downloadFile.Groups[1].Value
                    $fileUrl = $downloadFile.Groups[2].Value

                    if ($currentFileName -match "Win10") {
                        $win10Link = $fileUrl
                        $win10FileName = $currentFileName
                        WriteLog "Found Win10 link: $win10FileName"
                    }
                    elseif ($currentFileName -match "Win11") {
                        $win11Link = $fileUrl
                        $win11FileName = $currentFileName
                        WriteLog "Found Win11 link: $win11FileName"
                    }
                }

                # Update local cache with Download Center file details (Source C) for this model.
                # This runs during download (not during Get Models) so it won't slow the listview population.
                try {
                    $filesForCache = [System.Collections.Generic.List[pscustomobject]]::new()
                    if ($win10Link -and $win10FileName) {
                        $filesForCache.Add([pscustomobject]@{ Name = $win10FileName; Url = $win10Link })
                    }
                    if ($win11Link -and $win11FileName) {
                        $filesForCache.Add([pscustomobject]@{ Name = $win11FileName; Url = $win11Link })
                    }

                    if ($filesForCache.Count -gt 0) {
                        $cache = Import-SurfaceDriverIndexCache -DriversFolder $DriversFolder
                        $detailsEntry = [pscustomobject][ordered]@{
                            Model = $modelName
                            Link  = $modelLink
                            Files = @($filesForCache)
                        }

                        $newDetails = [System.Collections.Generic.List[pscustomobject]]::new()
                        foreach ($item in @($cache.DownloadCenterDetails)) {
                            if ($null -ne $item -and $item.PSObject.Properties['Link'] -and $item.Link -ne $modelLink) {
                                $newDetails.Add($item)
                            }
                        }
                        $newDetails.Add($detailsEntry)
                        $cache.DownloadCenterDetails = @($newDetails)
                        Save-SurfaceDriverIndexCache -Cache $cache -DriversFolder $DriversFolder
                    }
                }
                catch {
                    WriteLog "Surface cache: Failed updating Download Center details cache for '$modelName'. Error: $($_.Exception.Message)"
                }

                $useCachedDownloadCenterDetails = $true
            }
        }

        if ($useCachedDownloadCenterDetails) {
            # Decision logic to select the appropriate download link
            $downloadLink = $null
            $fileName = $null
            $downloadedVersion = $null # Track which version we are actually downloading

            if ($WindowsRelease -eq 10 -and $win10Link) {
                $downloadLink = $win10Link
                $fileName = $win10FileName
                $downloadedVersion = 10
                WriteLog "Exact match found for Win10."
            }
            elseif ($WindowsRelease -eq 11 -and $win11Link) {
                $downloadLink = $win11Link
                $fileName = $win11FileName
                $downloadedVersion = 11
                WriteLog "Exact match found for Win11."
            }
            elseif (-not $win10Link -and $win11Link) {
                # Only Win11 available, regardless of $WindowsRelease
                $downloadLink = $win11Link
                $fileName = $win11FileName
                $downloadedVersion = 11
                WriteLog "Exact match for Win$($WindowsRelease) not found. Falling back to available Win11 driver."
            }
            elseif ($win10Link -and -not $win11Link) {
                # Only Win10 available, regardless of $WindowsRelease
                $downloadLink = $win10Link
                $fileName = $win10FileName
                $downloadedVersion = 10
                WriteLog "Exact match for Win$($WindowsRelease) not found. Falling back to available Win10 driver."
            }
            # If both Win10 and Win11 links exist, but neither matches $WindowsRelease, $downloadLink remains $null.

            ### DOWNLOAD AND EXTRACT
            if ($downloadLink) {
                WriteLog "Selected Download Link for $modelName (Actual: Windows $downloadedVersion): $downloadLink"
                $status = "Downloading Win$downloadedVersion $fileName"
                if ($null -ne $ProgressQueue) { Invoke-ProgressUpdate -ProgressQueue $ProgressQueue -Identifier $modelName -Status $status }

                # Create directories
                if (-not (Test-Path -Path $DriversFolder)) {
                    WriteLog "Creating Drivers folder: $DriversFolder"
                    New-Item -Path $DriversFolder -ItemType Directory -Force | Out-Null
                }
                if (-Not (Test-Path -Path $modelPath)) {
                    WriteLog "Creating model folder: $modelPath"
                    New-Item -Path $modelPath -ItemType Directory -Force | Out-Null
                }
                else {
                    WriteLog "Model folder already exists: $modelPath"
                }

                ### DOWNLOAD
                $filePath = Join-Path -Path $makeDriversPath -ChildPath ($fileName)
				$contentType = Get-SurfaceDriverContentType -FileName $fileName
				$driverWorkspace = New-DriverExtractionWorkspace -Context $DriverOperationContext -DriversFolder $DriversFolder -FileName $fileName -FinalPath $modelPath -CachePath $filePath -ComponentName "$modelName | $fileName" -AllowShortName -RetainInstallerOnFailure
				try {
				WriteLog "Downloading $modelName driver file to '$($driverWorkspace.InputPath)'."
				Save-DriverPackageToWorkspace -Workspace $driverWorkspace -Source $downloadLink
                WriteLog "Download complete"

                $fileExtension = [System.IO.Path]::GetExtension($filePath).ToLower()

                ### EXTRACT
                if ($fileExtension -eq ".msi") {
                    $status = "Waiting for MSI lock..."
                    if ($null -ne $ProgressQueue) { Invoke-ProgressUpdate -ProgressQueue $ProgressQueue -Identifier $modelName -Status $status }

					Invoke-DriverMsiExtraction -Workspace $driverWorkspace -ProgressQueue $ProgressQueue -Identifier $modelName -ContentType $contentType
                }
                elseif ($fileExtension -eq ".zip") {
                    $status = "Extracting Win$downloadedVersion $fileName"
                    if ($null -ne $ProgressQueue) { Invoke-ProgressUpdate -ProgressQueue $ProgressQueue -Identifier $modelName -Status $status }
                    WriteLog "Extracting ZIP file to '$($driverWorkspace.OutputPath)'."
                    $ProgressPreference = 'SilentlyContinue'
					try { $null = Expand-Archive -LiteralPath $driverWorkspace.InputPath -DestinationPath $driverWorkspace.OutputPath -Force -ErrorAction Stop }
					catch {
						$zipException = [Exception]::new("ZIP extraction failed for '$fileName': $($_.Exception.Message) (error: $($_.FullyQualifiedErrorId)).", $_.Exception)
						$zipException.Data['DriverFailureStage'] = 'Extraction'
						throw $zipException
					}
                    $ProgressPreference = 'Continue'
                    WriteLog "Extraction complete"
                }
                else {
                    WriteLog "Unsupported file type: $fileExtension"
                    throw "Unsupported file type: $fileExtension"
                }
				Publish-DriverExtractionContent -Workspace $driverWorkspace -RequireInf -AllowProvisioningPackage -ContentType $contentType
				}
				catch {
					$failedDrivers.Add((Resolve-DriverPackageFailure -ErrorRecord $_ -IgnoreErrors $ignoreErrors `
						-Workspace $driverWorkspace -Make $make -Model $modelName -DriverName $fileName -Source $downloadLink `
						-ValidationParameters @{ RequireInf = $true; AllowProvisioningPackage = $true; ContentType = $contentType }))
					throw [Exception]::new("No usable drivers remain for Microsoft model '$modelName'. $($_.Exception.Message)", $_.Exception)
				}
				finally {
					$null = Remove-DriverExtractionWorkspace -Workspace $driverWorkspace
				}
        
				Set-DriverModelDownloadState -ModelPath $modelPath -State Complete -Context $DriverOperationContext
                # --- Compress to WIM if requested ---
                if ($CompressToWim) {
                    $status = "Compressing..."
                    if ($null -ne $ProgressQueue) { Invoke-ProgressUpdate -ProgressQueue $ProgressQueue -Identifier $modelName -Status $status }
                    $wimFileName = "$($modelName).wim"
                    # Corrected WIM path: WIM file should be next to the model folder, not inside it.
                    $destinationWimPath = Join-Path -Path $makeDriversPath -ChildPath $wimFileName
                    WriteLog "Compressing '$modelPath' to '$destinationWimPath'..."
                    try {
                        # Use the function from the imported common module
						$compressResult = Compress-DriverFolderToWim -SourceFolderPath $modelPath -DestinationWimPath $destinationWimPath -WimName $modelName -WimDescription $modelName `
							-PreserveSource:$PreserveSourceOnCompress -DriverOperationContext $DriverOperationContext -ErrorAction Stop
                        if ($compressResult) {
							$driverRelativePath = Join-Path -Path $make -ChildPath $wimFileName
                            WriteLog "Compression successful for '$modelName'."
                            $status = "Completed & Compressed"
                        }
                        else {
                            WriteLog "Compression failed for '$modelName'. Check verbose/error output from Compress-DriverFolderToWim."
                            $status = "Completed (Compression Failed)"
                            # Don't mark overall success as false, download/extract succeeded
                        }
                    }
                    catch {
                        WriteLog "Error during compression for '$modelName': $($_.Exception.Message)"
                        $status = "Completed (Compression Error)"
                        # Don't mark overall success as false
                    }
                }
                else {
                    $status = "Completed" # Final status if not compressing
                }
                # --- End Compression ---
        
                $success = $true # Mark success as download/extract was okay
            } # End if/elseif for .msi/.zip
            else {
                WriteLog "No suitable download link found for Windows $WindowsRelease (or fallback) for model $modelName."
                $status = "Error: No Win$($WindowsRelease)/Fallback link"
                $success = $false
            }
        }
        else {
            WriteLog "Failed to parse the download page for the driver file for model $modelName."
            $status = "Error: Parse failed"
            $success = $false
        }
    }
    catch {
        $status = "Error: $($_.Exception.Message)"
        WriteLog "Error saving Microsoft drivers for $($modelName): $($_.Exception.Message)"
        $success = $false
		if (-not $modelExisted) { Remove-DriverModelFolder -DriversFolder $DriversFolder -TargetFolder $modelPath -Description $modelName }
        # Enqueue the error status before returning
        if ($null -ne $ProgressQueue) { Invoke-ProgressUpdate -ProgressQueue $ProgressQueue -Identifier $modelName -Status $status }
        # Ensure return object is created even on error
        return [PSCustomObject]@{ Model = $modelName; Status = $status; Success = $success; DriverPath = $null; FailedDrivers = $failedDrivers.ToArray() }
    }
	finally {
		if ($null -ne $modelMutex) { $modelMutex.ReleaseMutex(); $modelMutex.Dispose() }
	}
    
    # Enqueue the final status (success or error) before returning
    if ($null -ne $ProgressQueue) { Invoke-ProgressUpdate -ProgressQueue $ProgressQueue -Identifier $modelName -Status $status }
    
    # Return the final status (this is still used by Receive-Job for final confirmation)
    return [PSCustomObject]@{ Model = $modelName; Status = $status; Success = $success; DriverPath = $driverRelativePath; FailedDrivers = $failedDrivers.ToArray() }
}

Export-ModuleMember -Function *