# Read-only environment inventory. It does not create or delete resources.
$ErrorActionPreference = 'Continue'

Write-Output 'Cloud operations lab: read-only preflight'
Write-Output "Windows: $([System.Environment]::OSVersion.VersionString)"
Write-Output "Logical processors: $([System.Environment]::ProcessorCount)"

try {
    $computer = Get-CimInstance Win32_ComputerSystem -ErrorAction Stop
    Write-Output ("Physical memory: {0:N1} GiB" -f ($computer.TotalPhysicalMemory / 1GB))
} catch {
    Write-Output 'Physical memory: unavailable to current process; check Windows Task Manager.'
}

try {
    $drive = Get-PSDrive -Name ([System.IO.Path]::GetPathRoot((Get-Location).Path).Substring(0, 1)) -ErrorAction Stop
    Write-Output ("Current drive free space: {0:N1} GiB" -f ($drive.Free / 1GB))
} catch {
    Write-Output 'Current drive free space: unavailable.'
}

foreach ($toolName in @('git', 'wsl', 'docker', 'kind', 'kubectl', 'vmrun')) {
    $tool = Get-Command $toolName -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -eq $tool) {
        Write-Output "$toolName : not found in current PATH"
        continue
    }
    Write-Output "$toolName : found in current PATH"
    switch ($toolName) {
        'git' { & $tool.Source --version }
        'wsl' { Write-Output 'WSL executable found; check installed distributions with wsl -l -v if needed.' }
        'docker' { & $tool.Source --version }
        'kind' { & $tool.Source version }
        'kubectl' { & $tool.Source version --client }
        'vmrun' { Write-Output 'VMware command-line tool found.' }
    }
}

Write-Output 'Preflight complete. A found command does not prove its service or backend is running.'
