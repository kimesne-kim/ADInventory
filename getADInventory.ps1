#Requires -RunAsAdministrator
# Licenced under MIT License. See: https://opensource.org/licenses/MIT

<#
.DESCRIPTION
getADInventory.ps1
This script collects hardware and software inventory information from all machines in a specified DHCP scope
using CIM sessions and saves the results in JSON and CSV formats. 

Licensed under CC BY-NC 4.0.
# Licenced under MIT License. See: https://opensource.org/licenses/MIT

.SYNOPSIS
PowerShell script to collect Active Directory inventory information from machines in a DHCP scope.
.\getADInventory.ps1 -dhcp_server 192.168.1.0 -scope_ids 192.168.10.0, 192.168.11.0
#>

##################################################################
################# Command Line Parameters ########################
##################################################################

param (
	$protocol_name,
	$stats_folder_name,
	$dhcp_server,
	[Array] $scope_ids,
	$archive_mode = $false,
	$filter_out_usb_disks = $true,
	$no_of_machines,
	[pscredential]$credential
)

$unattended_mode = $false;
$attended_mode = $true;
if ($PSBoundParameters.Count -ne 0) {
	$unattended_mode = $true;
	$attended_mode = $false;
	Write-Host "Unattended mode is ON. Using provided command line parameters.`n";
}


##################################################################
####################### Constants ################################
##################################################################

$DEFAULT_PROTOCOL = 'DCOM'; # Default protocol is DCOM
$DEFAULT_JSON_FILE_NAME = 'machines.json'; # Default file name to save the results
$DEFAULT_STATS_FOLDER = 'stats'; # Default statistics folder
$DEFAULT_TIMEOUT = 10; # Timeout for the session creation;
$DEFAULT_UUID_MAC_DELIMITER = '====';
$DEFAULT_MULTI_ITEM_DELIMITER = ' :==: ';

######################################################################
#################### Prompt the parameters ###########################
######################################################################

function Get-ADInventoryParameters {

	######################## Get Protocol #################################
	# If unattended mode is on and no protocol name is provided, use default
	# Otherwise use the provided protocol name or prompt the user
	if ($unattended_mode -and [string]::IsNullOrEmpty($protocol_name)) {
		$protocol_name = $DEFAULT_PROTOCOL; 
	}
	elseif ($attended_mode) {
		$protocol_name = Read-Host -Prompt "Enter the protocol to use for CIM sessions (WSMAN/DCOM). If WinRM is available, use WSMAN, else use DCOM. Default protocol is DCOM";
	}

	if ($protocol_name -eq 'WSMAN') {
		$session_protocol = New-CimSessionOption -Protocol WSMan;
		Write-Host "Using WSMAN protocol for CIM sessions.";
	}
	elseif ($protocol_name -eq 'DCOM') {
		$session_protocol = New-CimSessionOption -Protocol DCOM;
		Write-Host "Using DCOM protocol for CIM sessions.";
	}
	else {
		$session_protocol = New-CimSessionOption -Protocol DCOM; # Default protocol is DCOM
		Write-Host "Invalid protocol name: $protocol_name !`nUsing DCOM protocol for CIM sessions.";
	}

	########################## Get Stats Folder Name ##################################
	# If unattended mode is on and no stats folder name is provided, use default
	# Otherwise use the provided stats folder name or prompt the user
	if ($unattended_mode -and [string]::IsNullOrEmpty($stats_folder_name)) {
		$stats_folder_name_input = $DEFAULT_STATS_FOLDER;
	}
	elseif ($unattended_mode -and -not [string]::IsNullOrEmpty($stats_folder_name)) {
		$stats_folder_name_input = $stats_folder_name;
	}
	else {
		$stats_folder_name_input = Read-Host -Prompt "Enter the statistics folder name(e.g. stats) to save the CSV statistics or enter to use default 'stats' folder";
	}

	if (-not [string]::IsNullOrEmpty($stats_folder_name_input)) {
		$stats_folder_name = $stats_folder_name_input;
		Write-Host "Using statistics directory path: $stats_folder_name";
	}
	else {
		$stats_folder_name = $DEFAULT_STATS_FOLDER; # Default stats folder
		Write-Host "Using the default statistics directory path: $stats_folder_name";
	}

	################################## Get archive mode #################################
	# If unattended mode is on, use the provided archive mode (default is false)
	# Otherwise prompt the user
	if ($unattended_mode) {
		Write-Host "Archive mode is set to: $archive_mode";
	}
	else {
		$archive_mode_input = Read-Host -Prompt "Enable archive mode to save previous statistics files in an archive folder? (y/n). Default is n";
		if ($archive_mode_input -eq 'y' -or $archive_mode_input -eq 'Y') {
			$archive_mode = $true;
		}
		else {
			$archive_mode = $false;
		}
		Write-Host "Archive mode is set to: $archive_mode";
	}

	########################## Get DHCP Server and Scope IDs ############################
	# Use the provided DHCP server in unattended mode or prompt the user
	if ($attended_mode -or [string]::IsNullOrEmpty($dhcp_server)) {
		$dhcp_server = Read-Host -Prompt "Enter the DHCP server IP address: (ex: 192.168.1.1)";
	}
	Write-Host "Using DHCP server: $dhcp_server";

	# Use the provided scope IDs or prompt the user
	# Multiple scope ids may be provided
	if ($attended_mode -or $scope_ids.Count -eq 0) {
		$scope_ids = Read-Host -Prompt "Enter the DHCP scope ID (ex: 192.168.10.0) or multiple IDs (ex: '192.168.10.0','192.168.11.0')";
		# Split the scope IDs by comma and remove any whitespace
		$scope_ids = $scope_ids -split ',' | ForEach-Object { $_.Trim() };
	}
	Write-Host "Using DHCP scope IDs: $scope_ids";


	########################### Get Number of Machines to Process ############################
	# If unattended mode is on and no limit is provided, use all machines
	# Otherwise use the provided limit or prompt the user
	if ($attended_mode) {
		$no_of_machines = Read-Host -Prompt "Enter the limit of the number of machines to process (skip for processing all machines)";
	}

	if (-not [string]::IsNullOrEmpty($no_of_machines)) {
		$no_of_machines = [int]$no_of_machines;
		if ($no_of_machines -lt 1) {
			Write-Host "The limit must be greater than 0. Using all machines.";
			$no_of_machines = $null;
		}
	}
	else {
		$no_of_machines = $null; # No limit
		Write-Host "Using all machines.";
	}

	########################### Get Domain Admin Credentials ############################
	# Use the provided credential or prompt the user
	if ($null -ne $credential -and $credential.getType().FullName -eq "System.Management.Automation.PSCredential") {
		Write-Host "Using provided domain administrator credentials.";
	}
	else {
		$credential = Get-Credential -Message "Enter domain administrator credentials";
	}

	Write-Output ($session_protocol, $stats_folder_name, $dhcp_server, $scope_ids, $no_of_machines, $credential);
}


##################################################################
############## Get Machine IPs from DHCP Server ##################
##################################################################

function get-ADInventoryDHCPLeasedAddresses {
	param (
		$protocol,
		[pscredential]$credential,
		$dhcp_server,
		$scope_id
	)

	# -SkipEditionCheck parameter is available in PowerShell 7.2.6 and later
	# Check if the parameter is available otherwise it will give an error in earlier versions
	if (Get-Command import-module | Select-Object -ExpandProperty ParameterSets | select-string "SkipEditionCheck") { 
		import-Module DhcpServer -SkipEditionCheck;
	}

	# Create a CIM session to the DHCP server
	try {
		$admin_session = New-CimSession -ComputerName $dhcp_server -SessionOption $protocol -Credential $credential -ErrorAction Stop -OperationTimeoutSec $DEFAULT_TIMEOUT;
		# Get all DHCP leases from the server
		$leases = Get-DhcpServerv4Lease -CimSession $admin_session -AllLeases -ScopeId $scope_id -ErrorAction Stop;
	}
	catch {
		Write-Error "Cannot create CIM session to the DHCP server: $dhcp_server. Please check the server address and credentials.";
		# Exit the script
		exit 1;
	}
	finally {
		# Close the CIM session to the DHCP server
		Remove-CimSession -CimSession $admin_session;
	}

	# Filter out the leases that are not active
	$leases = $leases | Where-Object { $PSItem.addressState -ne 'InactiveReservation' }

	# $IPs = [String[]]::new($leases.Count) # does not work in PS 5.1
	$IPs = New-Object -TypeName 'String[]' -ArgumentList $leases.Count; # Fixed Size Array
	# foreach ($i in (0..($leases.Length - 1))) { 
	(0..($leases.Length - 1)) | ForEach-Object { 
		$IPs[$PSItem] = $leases[$PSItem].IPAddress; #.IPAddressToString
	}
	Write-Output $IPs;
}


##################################################################
################## Create CIM sessions ###########################
##################################################################

function new-ADInventorySessionsForAccesibleMachines {
	param (
		$protocol,
		[pscredential]$credential,
		$IPs
	)

	# Create possible CIM sessions for each machine in a fixed size array
	# Some machines may not be reachable, in which case we will skip them
	# $possible_sessions = [Object[]]::new($IPs.Length); # does not work in PS 5.1
	$possible_sessions = New-Object -TypeName 'Object[]' -ArgumentList $IPs.Length; # Fixed Size Array


	# Some machines may not be reachable, so we need to catch the errors
	# $session_id is used to keep track of the number of successful sessions
	$session_id = 0

	# Make sure to set the error action preference to stop on session creation errors
	$ErrorActionPreference = 'Stop'

	foreach ($i in (0..($IPs.Length - 1))) {
		try {
			$current_session = New-CimSession -ComputerName $IPs[$i] -SessionOption $protocol -Credential $credential -OperationTimeoutSec $DEFAULT_TIMEOUT;
			# If the session is created successfully, add it to the $sessions array
			# And increment the session_id
			if ($null -ne $current_session) {
				$possible_sessions[$i] = $current_session;
				$session_id = $session_id + 1;
				Write-Host "Session is established: $($IPs[$i])";
			}
		}
		catch {
			Write-Warning "Session is NOT established: $($IPs[$i])";
		}
	}
	
	# Create a new array for successful sessions
	$no_of_sessions = $session_id; # Number of successful sessions
	# $sessions = [Object[]]::new($no_of_sessions); # does not work in PS 5.1
	$sessions = New-Object -TypeName 'Object[]' -ArgumentList $no_of_sessions; # Fixed Size Array
	# Copy the successful sessions to the new array
	$j = 0; # Index for the successful sessions array ($sessions)
	for ($i = 0; $i -lt $possible_sessions.Length; $i++) {
		# If the session is not null, add it to the $sessions array
		if ($null -ne $possible_sessions[$i]) {
			# If the session is null, skip it
			$sessions[$j] = $possible_sessions[$i];
			$j++;
		}
	}

	Write-Output $sessions;
}


##################################################################
################## Invoke CIM commands ###########################
##################################################################


# Invoke Cim commands to get system information
function Get-ADInventoryAllInfo {
	param (
		$sessions,
		$oldUUIDMap,
		$uuid_mac_delimiter,
		$timeout
	)

	# Map IP's with cim results
	$cimResults = [ordered]@{}
	
	# Iterate all successful sessions
	foreach ($i in (0..($sessions.Length - 1))) {
		try {
			# First get the system product UUID and MAC address in order to create a better unique identifier
			$systemProduct = Get-CimInstance -CimSession $sessions[$i] -ClassName win32_computersystemproduct -ErrorAction Stop -OperationTimeoutSec $timeout;
			$network = Get-CimInstance -CimSession $sessions[$i] -ClassName Win32_NetworkAdapterConfiguration -ErrorAction Stop -OperationTimeoutSec $timeout;

			# Use the system product UUID and MAC address to create a better unique identifier
			$uuid = $systemProduct.UUID;
			$mac = $network | Where-Object { $_.IPEnabled -and $_.DHCPenabled -and $_.MacAddress } | Select-Object -First 1 -ExpandProperty MACAddress;
			# Some machines may have manual IP configuration, so we need to check if no MAC address is found
			if ($null -eq $mac) {
				$mac = $network | Where-Object { $_.IPEnabled -and $_.MacAddress } | Select-Object -First 1 -ExpandProperty MACAddress;
			}
			$betterUUID = "$uuid$uuid_mac_delimiter$mac";
			
			# If this machine is already in the old UUID map, skip it
			if ($null -ne $uuid -and $null -ne $mac -and $oldUUIDMap.Contains($betterUUID) -and $oldUUIDMap[$betterUUID].ContainsKey('cimResults')) {
				Write-Host "Machine is already in the old UUID map: $($sessions[$i].ComputerName) with UUID: $betterUUID. Skipping...";
				$cimResults[$sessions[$i].ComputerName] = [ordered]@{};
				$cimResults[$sessions[$i].ComputerName].systemProduct = $systemProduct;
				$cimResults[$sessions[$i].ComputerName].network = $network;
				continue; # Skip this machine if it is already in the old UUID map
			}

			# If the machine is not in the old UUID map, continue to get other CIM instances

			$bios = Get-CimInstance -CimSession $sessions[$i] -ClassName win32_bios -ErrorAction Stop -OperationTimeoutSec $timeout;
			$processor = Get-CimInstance -CimSession $sessions[$i] -ClassName win32_processor -ErrorAction Stop -OperationTimeoutSec $timeout;
			$printer = Get-CimInstance -CimSession $sessions[$i] -ClassName win32_printer -ErrorAction Stop -OperationTimeoutSec $timeout;
			$keyboard = Get-CimInstance -CimSession $sessions[$i] -ClassName win32_keyboard -ErrorAction Stop -OperationTimeoutSec $timeout;
			$memory_device = Get-CimInstance -CimSession $sessions[$i] -ClassName win32_memorydevice -ErrorAction Stop -OperationTimeoutSec $timeout;
			$physical_memory = Get-CimInstance -CimSession $sessions[$i] -ClassName Win32_PhysicalMemory -ErrorAction Stop -OperationTimeoutSec $timeout;
			$disk = Get-CimInstance -CimSession $sessions[$i] -ClassName win32_diskdrive -ErrorAction Stop -OperationTimeoutSec $timeout;
			$video = Get-CimInstance -CimSession $sessions[$i] -ClassName win32_videocontroller -ErrorAction Stop -OperationTimeoutSec $timeout;
			$monitor = Get-CimInstance -CimSession $sessions[$i] -ClassName win32_desktopmonitor -ErrorAction Stop -OperationTimeoutSec $timeout;
			$os = Get-CimInstance -CimSession $sessions[$i] -ClassName cim_operatingsystem -ErrorAction Stop -OperationTimeoutSec $timeout;
			# VERY SLOWWW
			$system = Get-CimInstance -CimSession $sessions[$i] -ClassName cim_system -ErrorAction Stop -OperationTimeoutSec $timeout;
			$sound = Get-CimInstance -CimSession $sessions[$i] -ClassName Win32_SoundDevice -ErrorAction Stop -OperationTimeoutSec $timeout;

			# Add the IP address as key 
			$cimResults[$sessions[$i].ComputerName] = [ordered]@{};
			# Add the results to the cimResults
			$cimResults[$sessions[$i].ComputerName].bios = $bios;
			$cimResults[$sessions[$i].ComputerName].processor = $processor;
			$cimResults[$sessions[$i].ComputerName].printer = $printer;
			$cimResults[$sessions[$i].ComputerName].keyboard = $keyboard;
			$cimResults[$sessions[$i].ComputerName].memory_device = $memory_device;
			$cimResults[$sessions[$i].ComputerName].physical_memory = $physical_memory;
			$cimResults[$sessions[$i].ComputerName].disk = $disk;
			$cimResults[$sessions[$i].ComputerName].video = $video;
			$cimResults[$sessions[$i].ComputerName].monitor = $monitor;
			$cimResults[$sessions[$i].ComputerName].os = $os;
			$cimResults[$sessions[$i].ComputerName].system = $system;
			$cimResults[$sessions[$i].ComputerName].systemProduct = $systemProduct;
			$cimResults[$sessions[$i].ComputerName].network = $network;
			$cimResults[$sessions[$i].ComputerName].sound = $sound;

			Write-Host "CimInstances are accessed for: $($sessions[$i].ComputerName)";
		}
		catch {
			Write-Warning "CimInstances cannot be accessed for: $($sessions[$i].ComputerName)";
		}
		finally {
			# Close the CIM session
			Remove-CimSession -CimSession $sessions[$i];
		}
	}

	Write-Host "Access of CimInstances is completed. `n";

	# Return the results
	Write-Output $cimResults;
}


##################################################################
################## Create Table by UUID ##########################
##################################################################

function Read-ADInventoryOldUUIDMap {
	param (
		$stats_folder_name
	)

	# Read the last stored file
	if (Test-Path -Path "$stats_folder_name\$scope_id-$DEFAULT_JSON_FILE_NAME") {
		Write-Host "Reading the last stored file: $stats_folder_name\$scope_id-$DEFAULT_JSON_FILE_NAME `n";
		$jsonContent = Get-Content -Path "$stats_folder_name\$scope_id-$DEFAULT_JSON_FILE_NAME" -Raw | ConvertFrom-Json;

		# Loop through the properties in order and create an ordered dictionary
		# Convert from PSObject to ordered dictionary
		$oldUUIDMap = [ordered]@{};
		foreach ($property in $jsonContent.PSObject.Properties) {
			# Don't use `ConvertFrom-Json -AsHashtable` because it is not supported in the older PowerShell versions
			$oldUUIDMap[$property.Name] = ($property.Value | ConvertTo-Json -Depth 3 | ConvertFrom-Json | ConvertPSObjectToHashtable);
		}
	}
	else {
		Write-Warning "File not found: $stats_folder_name\$scope_id-$DEFAULT_JSON_FILE_NAME. Creating a new file.";
		$oldUUIDMap = [ordered]@{};
	}
	Write-Output $oldUUIDMap;
}

function New-ADInventoryUUIDMap {
	param (
		$CimResults,
		$oldUUIDMap,
		$uuid_mac_delimiter
	)

	# Clone the old UUID map to preserve the old data
	$UUIDmap = [ordered]@{}
	$UUIDmap = New-DeepClonedObject($oldUUIDMap);

	# Iterate all successful sessions
	foreach ($ip in $CimResults.Keys) {
		try {
			# Get the system product UUID (It may be same for different machines)
			$uuid = $CimResults[$ip].systemProduct.UUID;
			# Get mac address from the network adapter configuration
			$mac = $CimResults[$ip].network | Where-Object { $_.IPEnabled -and $_.DHCPenabled -and $_.MacAddress } | Select-Object -First 1 -ExpandProperty MACAddress;
			# Some machines may have manual IP configuration, so we need to check if no MAC address is found
			if ($null -eq $mac) {
				$mac = $CimResults[$ip].network | Where-Object { $_.IPEnabled -and $_.MacAddress } | Select-Object -First 1 -ExpandProperty MACAddress;
			}

			# Sometimes, UUID may not be unique. Concatenate the IP and MAC address to create a better unique identifier.
			$betterUUID = "$uuid$uuid_mac_delimiter$mac";
			Write-Host "`nProcessing IP: $ip with UUID: $betterUUID";

			# If the old results contain the UUID, change the current IP address cause it may be changed sometimes
			if ($oldUUIDMap.Contains($betterUUID)) {
				Write-Host "Old data contains this machine: IP: $ip, UUID: $betterUUID. Updating only the current IP address.";
				$UUIDmap[$betterUUID].currentIP = $ip;
			}

			# If the old results does not contain the UUID or cimResults in it, create a new entry
			if (-not $oldUUIDMap.Contains($betterUUID) -or -not $oldUUIDMap[$betterUUID].ContainsKey('cimResults')) {
				Write-Host "Old data does not contain this machine: IP: $ip, UUID: $betterUUID. It will be added to the new UUID map.";
				if ($null -ne $uuid -and $null -ne $mac) {
					$UUIDmap[$betterUUID] = [ordered]@{}
					# Add the IP address to the UUID map
					$UUIDmap[$betterUUID].currentIP = $ip;
					# Add all other information to the UUID map
					$UUIDmap[$betterUUID].cimResults = New-DeepClonedObject($CimResults[$ip]);
					Write-Host "New UUID map entry created: IP: $ip, UUID: $betterUUID";
				}
				else {
					Write-Warning "UUID or MAC address is null for IP: $ip";
					Write-Warning "UUID: $uuid";
					Write-Warning "MAC: $mac";
					Write-Host $_;
					Write-Host $_.ScriptStackTrace;
				}
			}
		}
		catch {
			Write-Warning "UUID or MAC address cannot be accessed for IP: $ip";
			Write-Host $_;
			Write-Host $_.ScriptStackTrace;
		}
	}

	Write-Host "Processing completed. `n";

	# Return the results
	Write-Output $UUIDmap;
}

######################################################################
######################## Utility Functions ###########################
######################################################################

function New-DeepClonedObject {
	[CmdletBinding()]
	param(
		$InputObject
	)
	process {
		if ($InputObject -is [hashtable]) {
			$clone = @{}
			foreach ($key in $InputObject.Keys) {
				$clone[$key] = New-DeepClonedObject $InputObject[$key]
			}
			return $clone
		}
		else {
			return $InputObject
		}
	}
}

# Source - https://stackoverflow.com/questions/3740128/pscustomobject-to-hashtable
# Posted by Dave Wyatt
# Retrieved 2025-11-06, License - CC BY-SA 4.0

function ConvertPSObjectToHashtable {
	param (
		[Parameter(ValueFromPipeline)]
		$InputObject
	)

	process {
		if ($null -eq $InputObject) { return $null }

		if ($InputObject -is [System.Collections.IEnumerable] -and $InputObject -isnot [string]) {
			$collection = @(
				foreach ($object in $InputObject) { ConvertPSObjectToHashtable $object }
			)

			Write-Output -NoEnumerate $collection
		}
		elseif ($InputObject -is [psobject]) {
			$hash = @{}

			foreach ($property in $InputObject.PSObject.Properties) {
				$hash[$property.Name] = (ConvertPSObjectToHashtable $property.Value).PSObject.BaseObject
			}

			$hash
		}
		else {
			$InputObject
		}
	}
}
function ConvertHashtableToPSObject {
	param (
		[Parameter(ValueFromPipeline)]
		$InputObject
	)
	process {
		Write-Output $InputObject | ConvertTo-Json | ConvertFrom-Json;
	}
}


######################################################################
#################### Create JSON Statistics ##########################
######################################################################

function New-ADInventoryJSONStatistics {
	param (
		$scope_id,
		$stats_folder_name,
		$CimResults,
		$newUUIDmap
	)

	# Create stats directory if it does not exist
	if (-not (Test-Path -Path $stats_folder_name)) {
		New-Item -ItemType Directory -Path $stats_folder_name | Out-Null;
	}

	Write-Host "Modifiying the JSON file with the new results...`n";
	$newUUIDmap | ConvertTo-Json -Depth 4 | Out-File ".\$stats_folder_name\$scope_id-$DEFAULT_JSON_FILE_NAME";

	if ($archive_mode) {
		Write-Host "Saving the new results as archive files...`n";
		# Create archive folder if it does not exist
		if (-not (Test-Path -Path "$stats_folder_name\archive")) {
			New-Item -ItemType Directory -Path "$stats_folder_name\archive" | Out-Null;
		}
		$datetime = Get-Date -Format "yyyy-MM-dd_HH-mm-ss";
		$CimResults | ConvertTo-Json -Depth 3 | Out-File ".\$stats_folder_name\archive\$scope_id-$DEFAULT_JSON_FILE_NAME-Raw-depth3-$datetime.json"
		$newUUIDmap | ConvertTo-Json -Depth 4 | Out-File ".\$stats_folder_name\archive\$scope_id-$DEFAULT_JSON_FILE_NAME-depth4-$datetime.json"
	}
}


######################################################################
#################### Create CSV Statistics ##########################
######################################################################

function New-ADInventoryCSVStatistics {

	# TODO: Sometimes Excel cannot open the CSV files properly.
	# TODO: Some records are seen as System.Object[] in the CSV file. Fix it.

	param(
		$uuid_mac_delimiter,
		$multi_item_delimiter,
		$scope_id,
		$stats_folder_name
	)

	if (-not (Test-Path ".\$stats_folder_name\$scope_id-$DEFAULT_JSON_FILE_NAME")) {
		Write-Host "File .\$stats_folder_name\$scope_id-$DEFAULT_JSON_FILE_NAME does not exist. Skipping...";
		return;
	}

	# Create csv directory if it does not exist
	if (-not (Test-Path -Path "$stats_folder_name\csv")) {
		New-Item -ItemType Directory -Path "$stats_folder_name\csv" | Out-Null;
	}

	$csv_folder_path = ".\$stats_folder_name\csv\$scope_id";

	# Don't use `ConvertFrom-Json -AsHashtable` because it is not supported in the older PowerShell versions
	$hashtable_of_json = Get-Content ".\$stats_folder_name\$scope_id-$DEFAULT_JSON_FILE_NAME" | ConvertFrom-Json | ConvertPSObjectToHashtable;

	# BIOS MANUFACTURER STATISTICS
	$hashtable_of_json.GetEnumerator() | ForEach-Object { 
		Write-Output @{
			'UUID'   = $_.Key.split($uuid_mac_delimiter)[0];
			'MAC'    = $_.Key.split($uuid_mac_delimiter)[1];
			'CSName' = $_.Value.cimResults.os.CSName;
			'IP'     = $_.Value.currentIP;
			'BIOS'   = $_.Value.cimResults.bios.Manufacturer 
		} } | ConvertHashtableToPSObject | Select-Object uuid, mac, CSName, IP, bios | ConvertTo-Csv | Out-File "$csv_folder_path-bios.csv"

	# PROCESSOR STATISTICS
	$hashtable_of_json.GetEnumerator() | ForEach-Object { Write-Output @{
			'UUID'          = $_.Key.split($uuid_mac_delimiter)[0];
			'MAC'           = $_.Key.split($uuid_mac_delimiter)[1];
			'CSName'        = $_.Value.cimResults.os.CSName;
			'IP'            = $_.Value.currentIP;
			'Name'          = $_.Value.cimResults.processor.Name;
			'numberOfCores' = $_.Value.cimResults.processor.NumberOfCores;
			'DataWidth'     = $_.Value.cimResults.processor.DataWidth;
			'AddressWidth'  = $_.Value.cimResults.processor.AddressWidth;
			'MaxClockSpeed' = $_.Value.cimResults.processor.MaxClockSpeed 
		} } | ConvertHashtableToPSObject | Select-Object UUID, MAC, CSName, IP, Name, numberOfCores, dataWidth, addressWidth, maxClockSpeed | ConvertTo-Csv | Out-File "$csv_folder_path-processor.csv";

	# OS VERSION STATISTICS
	$hashtable_of_json.GetEnumerator() | ForEach-Object { Write-Output @{
			'UUID'       = $_.Key.split($uuid_mac_delimiter)[0];
			'MAC'        = $_.Key.split($uuid_mac_delimiter)[1];
			'CSName'     = $_.Value.cimResults.os.CSName;
			'IP'         = $_.Value.currentIP;
			'OS_arch'    = $_.Value.cimResults.os.OSArchitecture;
			'OS_name'    = $_.Value.cimResults.os.Caption;
			'OS_version' = $_.Value.cimResults.os.Version;
			'country'    = $_.Value.cimResults.os.CountryCode;
			'OS_lang'    = $_.Value.cimResults.os.OSLanguage;
			'TimeZone'   = $_.Value.cimResults.os.CurrentTimeZone;
		} } | ConvertHashtableToPSObject | Select-Object uuid, mac, CSName, IP, os_arch, os_name, os_version, country, os_lang, timezone | ConvertTo-Csv | Out-File "$csv_folder_path-os.csv";

	# SYSTEM MANUFACTURER AND MODEL STATISTICS
	$hashtable_of_json.GetEnumerator() | ForEach-Object { Write-Output @{
			'UUID'         = $_.Key.split($uuid_mac_delimiter)[0];
			'MAC'          = $_.Key.split($uuid_mac_delimiter)[1];
			'CSName'       = $_.Value.cimResults.os.CSName;
			'IP'           = $_.Value.currentIP;
			'Manufacturer' = $_.Value.cimResults.system[0].Manufacturer.Trim();
			'Model'        = $_.Value.cimResults.system[0].Model.Trim() 
		} } | ConvertHashtableToPSObject | Select-Object uuid, mac, CSName, IP, manufacturer, model | ConvertTo-Csv | Out-File "$csv_folder_path-system.csv"

	# MONITOR STATISTICS
	$hashtable_of_json.GetEnumerator() | ForEach-Object { Write-Output @{
			'UUID'                 = $_.Key.split($uuid_mac_delimiter)[0];
			'MAC'                  = $_.Key.split($uuid_mac_delimiter)[1];
			'CSName'               = $_.Value.cimResults.os.CSName;
			'IP'                   = $_.Value.currentIP;
			'noOfMonitors'         = $_.Value.cimResults.video.length;
			'bits'                 = $_.Value.cimResults.video.CurrentBitsPerPixel -join $multi_item_delimiter;
			'horizontalvertical'   = '' + ($_.Value.cimResults.video.CurrentHorizontalResolution -join $multi_item_delimiter) + ' x ' + ($_.Value.cimResults.video.CurrentVerticalResolution -join $multi_item_delimiter);
			'horizontal'           = $_.Value.cimResults.video.CurrentHorizontalResolution -join $multi_item_delimiter;
			'vertical'             = $_.Value.cimResults.video.CurrentVerticalResolution -join $multi_item_delimiter;
			'maxrefresh'           = $_.Value.cimResults.video.MaxRefreshRate -join $multi_item_delimiter;
			'videoprocessor'       = $_.Value.cimResults.video.VideoProcessor -join $multi_item_delimiter;
			'adaptercompatibility' = $_.Value.cimResults.video.AdapterCompatibility -join $multi_item_delimiter;
			'adapterram'           = $_.Value.cimResults.video.AdapterRAM -join $multi_item_delimiter 
		} } | ConvertHashtableToPSObject | Select-Object uuid, mac, CSName, ip, noOfMonitors, bits, horizontalvertical, horizontal, vertical, maxrefresh, videoprocessor, adaptercompatibility, adapterram | ConvertTo-Csv | Out-File "$csv_folder_path-video.csv"

	# DISK STATISTICS
	$hashtable_of_json.GetEnumerator() | ForEach-Object {
		if ($_.Value.cimResults.disk -is [Array]) {
			$total = (($_.Value.cimResults.disk.Size) | Measure-Object -Sum).Sum 
		}
		else { 
			$total = $_.Value.cimResults.disk.Size 
		} 
		# Filter out the USB disks
		if ($filter_out_usb_disks) {
			$disks = $_.Value.cimresults.disk;
			if ($_.Value.cimResults.disk -is [Array]) {
				$filteredDisks = @();
				$disks | ForEach-Object { 
					$disk = $_;
					if ($disk.interfaceType -ne "USB") { 
						$filteredDisks += $disk;
					}
				}
				$_.Value.cimresults.disk = $filteredDisks;
			}
		}
		Write-Output @{
			'UUID'        = $_.Key.split($uuid_mac_delimiter)[0];
			'MAC'         = $_.Key.split($uuid_mac_delimiter)[1];
			'CSName'      = $_.Value.cimResults.os.CSName;
			'IP'          = $_.Value.currentIP;
			'noOfDisks'   = $_.Value.cimResults.disk.length;
			'DiskCaption' = $_.Value.cimResults.disk.Caption -join $multi_item_delimiter;
			'DiskSize'    = $total / 1GB 
		} } | ConvertHashtableToPSObject | Select-Object uuid, mac, CSName, IP, noOfDisks, DiskCaption, DiskSize | ConvertTo-Csv | Out-File "$csv_folder_path-disk.csv"

	# PHYSICAL MEMORY STATISTICS
	$hashtable_of_json.GetEnumerator() | ForEach-Object { 
		$manufacturer = if ($null -eq $_.Value.cimResults.physical_memory.Manufacturer) { '' } else { $_.Value.cimResults.physical_memory.Manufacturer };
		if ($_.Value.cimResults.physical_memory -is [Array]) {
			$manufacturer = $_.Value.cimResults.physical_memory.Manufacturer -join $multi_item_delimiter;
			$manufacturer = $manufacturer -replace '\s+', ' ';
			# Remove extra spaces
		}
		Write-Output @{
			'UUID'         = $_.Key.split($uuid_mac_delimiter)[0];
			'MAC'          = $_.Key.split($uuid_mac_delimiter)[1];
			'CSName'       = $_.Value.cimResults.os.CSName;
			'IP'           = $_.Value.currentIP;
			'noOfDevices'  = $_.Value.cimResults.physical_memory.length;
			'manufacturer' = $manufacturer;
			# cimResults.physical_memory is an hashtable so we cannot use Measure-Object directly
			# 'total'        = (($_.Value.cimResults.physical_memory) | Measure-Object -Property Capacity -Sum).Sum / 1GB 
			'total'        = (($_.Value.cimResults.physical_memory) | ConvertHashtableToPSObject | Measure-Object -Property Capacity -Sum).Sum / 1GB 
		} 
	} | ConvertHashtableToPSObject | Select-Object uuid, mac, CSName, IP, noOfDevices, manufacturer, total | ConvertTo-Csv | Out-File "$csv_folder_path-memory.csv"
}

######################################################################
#################### Start the main script ###########################
######################################################################

Write-Host "Checking if RSAT-DHCPServer-Tools is installed... If not, please install it.";
if ((Get-WindowsCapability -Online -Name Rsat.DHCP.Tools~~~~0.0.1.0).state -ne "Installed") {
	Write-Warning "RSAT-DHCPServer-Tools is not installed. Please install it using 'Add-WindowsCapability -Online -Name Rsat.DHCP.Tools~~~~";
	exit 1;
}
else {
	Write-Host "RSAT-DHCPServer-Tools is installed.`n";
}

# Get parameters from command parameters or from user interactively
$protocol, $stats_folder_name, $dhcp_server, $scope_ids, $no_of_machines, $credential = Get-ADInventoryParameters;

foreach ($scope_id in $scope_ids) {
	Write-Host "-----------------------------------`n";
	Write-Host "Starting the scope: $scope_id `n";

	# Get the DHCP server IP address and scope ID
	$IPs = get-ADInventoryDHCPLeasedAddresses -protocol $protocol -credential $credential -dhcp_server $dhcp_server -scope_id $scope_id;
	Write-Host "Number of DHCP leased IPs in scope ${scope_id}: $($IPs.Length) `n";

	# If the number of machines is limited, slice the array to the limit
	if ($null -ne $no_of_machines) {
		Write-Host "Limiting the number of machines to process: $no_of_machines `n";
		$IPs = $IPs[0..($no_of_machines - 1)];
	}

	Write-Host "Reading the old data from the previously stored file...`n";
	$oldUUIDMap = Read-ADInventoryOldUUIDMap -stats_folder_name $stats_folder_name;

	Write-Host "Creating sessions for accessible machines...`n";
	$sessions = new-ADInventorySessionsForAccesibleMachines -protocol $protocol -credential $credential -IPs $IPs;
	Write-Host "Number of successful sessions: $($sessions.Length) `n";

	if ($sessions.Length -eq 0) {
		Write-Warning "No successful sessions were created. Exiting the script.";
		exit;
	}

	Write-Host "Invoking CIM commands to get system information...`n";
	$CimResults = Get-ADInventoryAllInfo $sessions $oldUUIDMap $DEFAULT_UUID_MAC_DELIMITER $DEFAULT_TIMEOUT;

	Write-Host "Creating a new table by machines UUID using old data...`n";
	$newUUIDmap = New-ADInventoryUUIDMap $CimResults $oldUUIDMap $DEFAULT_UUID_MAC_DELIMITER;

	Write-Host "Creating JSON statistics files...`n";
	New-ADInventoryJSONStatistics -scope_id $scope_id -stats_folder_name $stats_folder_name -CimResults $CimResults -newUUIDmap $newUUIDmap;

	Write-Host "Creating CSV statistics files...`n";
	New-ADInventoryCSVStatistics -multi_item_delimiter $DEFAULT_MULTI_ITEM_DELIMITER -uuid_mac_delimiter $DEFAULT_UUID_MAC_DELIMITER -stats_folder_name $stats_folder_name -scope_id $scope_id;
}
