# 只读环境预检，不创建或删除任何资源。
$ErrorActionPreference = 'Continue'

Write-Output '云原生运维实验环境：只读预检'
Write-Output "Windows 版本：$([System.Environment]::OSVersion.VersionString)"
Write-Output "逻辑处理器数量：$([System.Environment]::ProcessorCount)"

try {
    $computer = Get-CimInstance Win32_ComputerSystem -ErrorAction Stop
    Write-Output ("物理内存：{0:N1} GiB" -f ($computer.TotalPhysicalMemory / 1GB))
} catch {
    Write-Output '物理内存：当前进程无法读取，请通过 Windows 任务管理器查看。'
}

try {
    $drive = Get-PSDrive -Name ([System.IO.Path]::GetPathRoot((Get-Location).Path).Substring(0, 1)) -ErrorAction Stop
    Write-Output ("当前驱动器可用空间：{0:N1} GiB" -f ($drive.Free / 1GB))
} catch {
    Write-Output '当前驱动器可用空间：无法读取。'
}

foreach ($toolName in @('git', 'wsl', 'docker', 'kind', 'kubectl', 'vmrun')) {
    $tool = Get-Command $toolName -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -eq $tool) {
        Write-Output "${toolName}：当前 PATH 中未找到"
        continue
    }
    Write-Output "${toolName}：当前 PATH 中已找到"
    switch ($toolName) {
        'git' { & $tool.Source --version }
        'wsl' { Write-Output '已找到 WSL 可执行文件；如有需要，可执行 wsl -l -v 查看已安装的发行版。' }
        'docker' { & $tool.Source --version }
        'kind' { & $tool.Source version }
        'kubectl' { & $tool.Source version --client }
        'vmrun' { Write-Output '已找到 VMware 命令行工具。' }
    }
}

Write-Output '预检完成。检测到命令并不代表对应服务或后端正在运行。'
