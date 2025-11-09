# Active Directory Inventory Collection Script

This PowerShell script collects hardware and software inventory information from all machines in a specified DHCP scope using CIM sessions and saves the results in JSON and CSV formats.

# Prerequisites

- Your machine does not need to be in the domain. You just need network connectivity to the target DHCP servers and the target clients.
- You should give proper credentials that have access to the target DHCP server and the machines on the domain.
- Your machine should have PowerShell 5.1 or later installed.
- Windows optional feature called **RSAT: DHCP Server Tools** should be installed to your machine.
- Run the command inside a dedicated folder. New subfolders and files will be created by the command.

# Features

- Parameters can be provided via command line (unattended mode) or interactively (attended mode).
- Finds all the current leased machine IPs using the provided DHCP Server IP.
- Establish sessions with each machine and collects inventory data from them using CIM sessions.
- Saves inventory data firstly in the JSON format. It checks for existing JSON files and updates them when invoked again without touching the old data. This allows periodic updates of the data.
- Archives the JSON files with timestamps for historical reference if needed.
- Generates CSV files from the JSON data for easier analysis on Excel or other tools.
- All output files are saved under a specified folder (default is `stats`).
- The number of machines to query may be limited to avoid long execution times in large environments.

# How to run

## Unattended mode

- Open PowerShell and navigate to the folder where `getADInventory.ps1` is located.
- Run the following command to execute the script in unattended mode:

```powershell
.\getADInventory.ps1 -dhcp_server 192.168.1.0 -scope_ids 192.168.10.0
```

- Multiple IP scopes can be specified by separating them with commas:

```powershell
.\getADInventory.ps1 -dhcp_server 192.168.1.0 -scope_ids 192.168.10.0, 192.168.11.0
```

- You can also specify the output folder for the generated files using the `-stats_folder_name` parameter:

```powershell
.\getADInventory.ps1 -dhcp_server 192.168.1.0 -scope_ids 192.168.10.0, 192.168.11.0 -stats_folder_name "statistics"
```

## Attended mode

- Run the script without any parameters:
- The following parameters will be prompted interactively:
  - protocol_name (WSMAN or DCOM with default DCOM)
  - json_file_name (default: machines.json)
  - archive_folder_name (default: archive)
  - stats_folder_name (default: stats)
  - dhcp_server
  - scope_ids (Separate multiple scope IDs with commas)
  - no_of_machines (default: no limit)
  - credential ($cred = Get-Credential may be used to input credentials)

# Output Structure

```
active_directory_inventory/
├─ getADInventory.ps1
├─ README.md
├─ WakeUpOnLAN.ps1
└─ stats/
   ├─ 192.168.10.0-machines.json
   ├─ 192.168.11.0-machines.json
   ├─ archive/
   │  ├─ 192.168.10.0-machines.json-depth4-2025-11-07_14-23-35.json
   │  ├─ 192.168.10.0-machines.json-Raw-depth3-2025-11-07_14-23-35.json
   │  ├─ 192.168.11.0-machines.json-depth4-2025-11-07_14-23-35.json
   │  ├─ 192.168.11.0-machines.json-Raw-depth3-2025-11-07_14-23-35.json
   │  ├─ ...
   ├─ csv/
   │  ├─ 192.168.10.0-bios.csv
   │  ├─ 192.168.10.0-disk.csv
   │  ├─ 192.168.10.0-memory.csv
   │  ├─ 192.168.10.0-os.csv
   │  ├─ ...
   │  ├─ 192.168.11.0-bios.csv
   │  ├─ 192.168.11.0-disk.csv
   │  ├─ 192.168.11.0-memory.csv
   │  ├─ 192.168.11.0-os.csv
   │  ├─ ...
```

# Bonus: How to run WakeUpOnLAN.ps1

- You can use the `WakeUpOnLAN.ps1` script to send Wake-on-LAN (WoL) packets to wake up machines in your network. Bios and network adapters must be configured to support WoL.
- You should be in the same LAN as the target machine since Wake-on-LAN packets are not routable across subnets by default.
- Run `Set-ExecutionPolicy -ExecutionPolicy Unrestricted -Scope CurrentUser` to allow script execution.
- Run the `.\WakeUpOnLAN.ps1` command with administrative privileges.
- When a security warning appears, select 'Run once'.

# License

- Licenced under MIT License. See: https://opensource.org/licenses/MIT
