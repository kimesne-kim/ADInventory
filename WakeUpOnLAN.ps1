function Get-BroadcastAddress {
    # Get the first active IPv4 adapter with DHCP, excluding virtual/loopback
    $adapter = Get-NetIPAddress -AddressFamily IPv4 |
    Where-Object {
        $_.PrefixOrigin -eq "Dhcp" -and # It is set when the adapter takes an IP address from DHCP (automatic configuration) but it is not set when the adapter is manually configured
        $_.AddressState -eq "Preferred" -and
        $_.IPAddress -ne "127.0.0.1" -and
        $_.InterfaceAlias -notmatch "Virtual|Loopback|VMware|Default Switch"
    } 
    # | Sort-Object InterfaceMetric  # gives error there are no objects in the pipe
    # | Select-Object -First 1
    

    if (-not $adapter -or $adapter.Count -eq 0) {
        throw "No suitable DHCP-based adapter found."
    }

    # Extract IP and subnet info
    $ipBytes = [System.Net.IPAddress]::Parse($adapter.IPAddress).GetAddressBytes()
    $prefixLength = $adapter.PrefixLength

    # Convert prefix length (CIDR) to subnet mask
    $maskBytes = @(0, 0, 0, 0)
    for ($i = 0; $i -lt 4; $i++) {
        $bits = [Math]::Min(8, $prefixLength)
        $maskBytes[$i] = [byte](256 - [Math]::Pow(2, 8 - $bits))
        $prefixLength -= $bits
    }

    # Calculate broadcast address
    $broadcastBytes = @(0, 0, 0, 0)
    for ($i = 0; $i -lt 4; $i++) {
        $broadcastBytes[$i] = $ipBytes[$i] -band $maskBytes[$i]
        $broadcastBytes[$i] = $broadcastBytes[$i] -bor (-bnot $maskBytes[$i] -band 0xFF)
    }

    return [System.Net.IPAddress]::Parse(($broadcastBytes -join '.'))
}


function Invoke-WakeOnLan {
    param (
        [Parameter(Mandatory)]
        [ValidatePattern('^([0-9A-Fa-f]{2}[:-]){5}([0-9A-Fa-f]{2})$')]
        [string]$MacAddress,
        [string]$BroadcastAddress,
        [int]$Port = 7
    )

    try {
        try {
            $BroadcastAddress = Get-BroadcastAddress
            if ([string]::IsNullOrWhiteSpace($BroadcastAddress) -eq $false) {
                Write-Host "Otomatik olarak algilanan yayin adresi: $BroadcastAddress"
                Write-Host "Onaylamak icin Enter tusuna basin yahut yeni bir adres girin:"
                $newBroadcastAddress = Read-Host
                if (-not [string]::IsNullOrWhiteSpace($newBroadcastAddress)) {
                    $BroadcastAddress = $newBroadcastAddress
                }
            }
            else {
                throw "Broadcast address is null or whitespace."
            }
        }
        catch {
            Write-Host "Broadcast(yayin) adresi giriniz:"
            $BroadcastAddress = Read-Host
        }

        # Print out the selected broadcast address
        Write-Host "Yayin adresi olarak $BroadcastAddress kullanilacak.`n"

        # Parse MAC address into byte array
        $macBytes = ($MacAddress -split '[:-]') | ForEach-Object {
            [Convert]::ToByte($_, 16)
        }

        # Build the magic packet
        $packet = New-Object 'System.Collections.Generic.List[Byte]'
        $packet.AddRange([byte[]](0..5 | ForEach-Object { [byte]0xFF }))
        for ($i = 0; $i -lt 16; $i++) {
            $packet.AddRange([byte[]]$macBytes)
        }

        # Send the packet
        $udpClient = New-Object System.Net.Sockets.UdpClient
        $udpClient.EnableBroadcast = $true

        $ipAddr = [System.Net.IPAddress]::Parse($BroadcastAddress)
        $remoteEP = New-Object System.Net.IPEndPoint($ipAddr, $Port)

        $null = $udpClient.Send($packet.ToArray(), $packet.Count, $remoteEP)

        Write-Host "$MacAddress MAC adresine sihirli paket gonderildi. ($BroadcastAddress yayin adresi uzerinden).`n"

        $udpClient.Close()
    }
    catch {
        Write-Error "Sihirli paket gonderme basarisiz: $_"
    }
}

function Test-ValidIPAddress {
    param (
        [string]$IPAddress
    )

    return [System.Net.IPAddress]::TryParse($IPAddress, [ref]$null)
}


Write-Host "Uyandirmak istediginiz makinenin MAC adresini girin (ornegin: AB-CD-EF-01-02-03):"
$mac = Read-Host

if (-not ($mac -match '^([0-9A-Fa-f]{2}[:-]){5}([0-9A-Fa-f]{2})$')) {
    Write-Host "Gecersiz MAC adresi formati. Programdan cikiliyor."
    [void][System.Console]::ReadLine()
    exit 1
}

Invoke-WakeOnLan -MacAddress $mac
Write-Host "Uyandirma islemi baslatildi." 
Write-Host "Makinenin acilmasi bekleniyor..."
Start-Sleep -Seconds 3


Write-Host "Makineye ping atmak istiyorsaniz makinenin IP adresini girin:"
$IP = Read-Host
if (-not $IP -or -not (Test-ValidIPAddress -IPAddress $IP)) {
    Write-Host "IP adresi gecersiz. Cikiliyor."
    [void][System.Console]::ReadLine()
    exit 1
}
Write-Host "$IP adresine ping atiliyor..."
$pingSuccess = $false
$retry = 0
$maxRetries = 30


while (-not $pingSuccess -and $retry -lt $maxRetries) {
    $pingReply = Test-Connection -ComputerName $IP -Count 1 -Quiet
    if ($pingReply) {
        Write-Host "Makine $IP adresine ping basarili!"
        $pingSuccess = $true
        break
    }
    else {
        Write-Host "$IP adresine ping basarisiz. Yeniden deneme $($retry + 1)/$maxRetries..."
        Start-Sleep -Seconds 5
        $retry++
    }
}

if (-not $pingSuccess) {
    Write-Host "Ping islemi basarisiz oldu."
}

Write-Host "Cikmak icin bir tusa basin..."
[void][System.Console]::ReadLine()