# CI only, on a throwaway machine, elevated: what windows.test.mjs needs from PowerShell.
# -Do install|update|uninstall|check runs the real app/setup.ps1 with this checkout as its source
# and prepared answers. -Break <function>: that function fails, the first time or (-Always) every time.
param([string]$Do, [string]$Answers = '', [string]$Break = '', [switch]$Always, [string]$Command = '')
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$keeperCode = (Resolve-Path "$PSScriptRoot\..\..").Path
$bad = 'C:\ldst-bad'
$hidden = "$env:ProgramFiles\ldst-hidden"

function Set-Policy([string]$path, [string]$name, $value) {
  if (-not (Test-Path $path)) { New-Item -Path $path -Force | Out-Null }
  if ($null -eq $value) { Remove-ItemProperty -Path $path -Name $name -ErrorAction SilentlyContinue } else { Set-ItemProperty -Path $path -Name $name -Value $value }
}
$system = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
$msi = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Installer'

function Set-Folders([string]$name, [scriptblock]$keep, [string[]]$more = @()) {
  $now = [Environment]::GetEnvironmentVariable($name, 'Machine') -split ';' | Where-Object { $_ } | Where-Object $keep
  [Environment]::SetEnvironmentVariable($name, (@($now) + $more) -join ';', 'Machine')
}

switch ($Do) {
  'prepare' {
    New-LocalUser -Name agent-user -Password (ConvertTo-SecureString $env:AGENT_PW -AsPlainText -Force) | Out-Null
    Add-LocalGroupMember -SID S-1-5-32-545 -Member agent-user
    New-Item -ItemType Directory C:\agent | Out-Null
    icacls.exe C:\agent /grant 'agent-user:(OI)(CI)F' | Out-Null
    # what the runner itself leaves open
    foreach ($d in 'HostedComputeAgent', 'Primer') {
      if (Test-Path "C:\ProgramData\GitHub\$d") { icacls.exe "C:\ProgramData\GitHub\$d" /inheritance:r /grant '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' /T /Q | Out-Null }
    }
    Set-Policy 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon' DefaultPassword $null
    foreach ($name in 'Path', 'PSModulePath') { Set-Folders $name { $_ -like "$env:SystemRoot*" -or $_ -like "$env:ProgramFiles\*" -or $_ -like "${env:ProgramFiles(x86)}\*" } }
  }
  'bad-on' {
    New-Item -ItemType Directory $hidden, "$bad\A B" -Force | Out-Null # below C:\ every user may add files
    foreach ($f in "$bad\svc.exe", "$hidden\svc.exe", "$bad\job.ps1", "$bad\A B\c.exe") { Set-Content $f 'x' }
    sc.exe create ldst-writable binPath= "$bad\svc.exe" | Out-Null
    sc.exe create ldst-spaces binPath= "$bad\A B\c.exe" | Out-Null
    sc.exe create ldst-hidden binPath= "$hidden\svc.exe" | Out-Null
    sc.exe create ldst-good binPath= "$env:SystemRoot\System32\cmd.exe /c exit" | Out-Null
    sc.exe create ldst-nssm binPath= "$env:SystemRoot\System32\cmd.exe /c exit" | Out-Null
    New-Item 'HKLM:\SYSTEM\CurrentControlSet\Services\ldst-nssm\Parameters' -Force | Out-Null
    Set-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\ldst-nssm\Parameters' Application "$bad\svc.exe"
    sc.exe create ldst-rights binPath= "$env:SystemRoot\System32\cmd.exe /c exit" | Out-Null
    sc.exe sdset ldst-rights 'D:(A;;CCLCSWRPWPDTLOCRRC;;;SY)(A;;CCDCLCSWRPWPDTLOCRSDRCWDWO;;;BA)(A;;CCDCLCSWRPWPLO;;;AU)' | Out-Null
    sc.exe create ldst-key start= disabled binPath= "$env:SystemRoot\System32\cmd.exe /c exit" | Out-Null
    $acl = Get-Acl 'HKLM:\SYSTEM\CurrentControlSet\Services\ldst-key'
    $acl.AddAccessRule((New-Object Security.AccessControl.RegistryAccessRule (New-Object Security.Principal.SecurityIdentifier 'S-1-5-32-545'), 'SetValue', 'Allow'))
    Set-Acl 'HKLM:\SYSTEM\CurrentControlSet\Services\ldst-key' $acl
    Set-Folders 'Path' { $true } $bad
    $telegram = "$(((Get-CimInstance Win32_UserProfile -Filter "SID='$((Get-LocalUser agent-user).SID.Value)'").LocalPath))\AppData\Roaming\Telegram Desktop"
    New-Item -ItemType Directory $telegram -Force | Out-Null
    foreach ($t in @('ldst-slash', "-File $($bad -replace '\\', '/')/job.ps1", ''), @('ldst-relative', '-File job.ps1', $bad)) {
      $a = if ($t[2]) { New-ScheduledTaskAction -Execute powershell.exe -Argument $t[1] -WorkingDirectory $t[2] } else { New-ScheduledTaskAction -Execute powershell.exe -Argument $t[1] }
      Register-ScheduledTask -TaskName $t[0] -Action $a -User SYSTEM | Out-Null
    }
    # the owner of a folder can always read its rights, so it must not be this account
    icacls.exe $hidden /setowner '*S-1-5-18' /T /Q | Out-Null
    icacls.exe $hidden /inheritance:r /grant '*S-1-5-18:(OI)(CI)F' /Q | Out-Null
    $a = New-ScheduledTaskAction -Execute powershell.exe -Argument "-File `"$bad\job.ps1`""
    Register-ScheduledTask -TaskName ldst-script -Action $a -User SYSTEM | Out-Null
    Add-LocalGroupMember -SID S-1-5-32-544 -Member agent-user
    Set-Policy $system EnableLUA 0
    Set-Policy $system ConsentPromptBehaviorUser 5
    Set-Policy $msi AlwaysInstallElevated 1
  }
  'bad-off' {
    foreach ($s in 'writable', 'spaces', 'hidden', 'good', 'nssm', 'rights', 'key') { sc.exe delete "ldst-$s" | Out-Null }
    foreach ($t in 'script', 'slash', 'relative') { Unregister-ScheduledTask -TaskName "ldst-$t" -Confirm:$false }
    Set-Folders 'Path' { $_ -ne $bad }
    Rename-Item "$((Get-CimInstance Win32_UserProfile -Filter "SID='$((Get-LocalUser agent-user).SID.Value)'").LocalPath)\AppData\Roaming\Telegram Desktop" 'was-telegram'
    Remove-LocalGroupMember -SID S-1-5-32-544 -Member agent-user
    Set-Policy $system EnableLUA 1
    Set-Policy $system ConsentPromptBehaviorUser 3
    Set-Policy $msi AlwaysInstallElevated $null
  }
  'service-on' { sc.exe create ldst-writable binPath= "$bad\svc.exe" | Out-Null }
  'service-off' { sc.exe delete ldst-writable | Out-Null }
  'admin-on' {
    New-LocalUser -Name ldst-other -Password (ConvertTo-SecureString $env:AGENT_PW -AsPlainText -Force) | Out-Null
    Add-LocalGroupMember -SID S-1-5-32-544 -Member ldst-other
  }
  'admin-off' { Remove-LocalUser -Name ldst-other }
  'as-agent' { # runs $Command as a real logon of the agent's account
    $secret = New-Object Management.Automation.PSCredential 'agent-user', (ConvertTo-SecureString $env:AGENT_PW -AsPlainText -Force)
    $out = "C:\agent\out-$([guid]::NewGuid()).txt"
    $p = Start-Process cmd.exe -ArgumentList "/d /s /c `"$Command > $out 2>&1`"" -Credential $secret -WorkingDirectory C:\agent -PassThru -WindowStyle Hidden
    $null = $p.Handle # else the exit code is lost
    $p.WaitForExit()
    [Console]::OutputEncoding = New-Object Text.UTF8Encoding $false
    [Console]::Write([IO.File]::ReadAllText($out))
    exit $p.ExitCode
  }
  'locks' { # why a profile cannot be removed
    . "$keeperCode\app\setup.ps1"
    Get-CimInstance Win32_UserProfile | Where-Object { $_.LocalPath -like '*lodestar*' } | ForEach-Object { "profile $($_.SID) loaded $($_.Loaded) references $($_.RefCount) $($_.LastUseTime)"
      $sid = $_.SID
      foreach ($h in "${sid}_Classes", $sid) { "hive ${h}: $(Test-Path "Registry::HKEY_USERS\$h")"; Add-Native; "unload: {0:x}" -f [LodestarLsa]::Unload($h) }
      try { $_ | Remove-CimInstance; 'removed now' } catch { "$($_.Exception.Message) $($_.Exception.HResult)" } }
    Get-CimInstance Win32_Process | ForEach-Object { $o = try { (Invoke-CimMethod $_ GetOwner).User } catch { }; if ($o -like '*lodestar*') { "process $($_.ProcessId) $($_.CommandLine)" } }
    Get-ChildItem C:\Users\lodestar-keeper -Recurse -Force -File -ErrorAction SilentlyContinue | ForEach-Object { $f = $_.FullName; try { [IO.File]::Open($f, 'Open', 'ReadWrite', 'None').Close() } catch { "locked $f $($_.Exception.InnerException.Message)" } }
    Get-ScheduledTask 'LodestarKeeper*' -ErrorAction SilentlyContinue
  }
  'left' { # what an uninstall must not leave
    if (Get-LocalUser lodestar-keeper -ErrorAction SilentlyContinue) { 'account' }
    if (Get-ScheduledTask 'LodestarKeeper*' -ErrorAction SilentlyContinue) { 'task' }
    Get-ChildItem $env:ProgramFiles -Filter 'LodestarKeeper*' | ForEach-Object { "folder $($_.Name)" }
    Get-ChildItem C:\Users -Filter 'lodestar-keeper*' | ForEach-Object { "profile $($_.Name)" }
    secedit.exe /export /cfg C:\rights.inf /areas USER_RIGHTS | Out-Null
    if ($env:KEEPER_SID -and (Select-String -Quiet -SimpleMatch $env:KEEPER_SID C:\rights.inf)) { 'right' }
  }
  'merge' { # KK13: which commits count
    . "$keeperCode\app\setup.ps1"
    $sha = 'a' * 40
    $good = [pscustomobject]@{ merge_commit_sha = $sha; merged_at = '2026-12-30'; number = 5; title = 'fix'; base = [pscustomobject]@{ ref = 'main' } }
    Get-Merge $sha @($good)
    foreach ($o in @{ merge_commit_sha = 'b' * 40 }, @{ merged_at = $null }, @{ base = [pscustomobject]@{ ref = 'other' } }, $null) {
      $list = if ($o) { $p = $good.psobject.Copy(); foreach ($k in $o.Keys) { $p.$k = $o[$k] }; @($p) } else { @() }
      try { Get-Merge $sha $list; 'TAKEN' } catch { 'refused' }
    }
  }
  'off' { . "$keeperCode\app\setup.ps1"; Set-Enabled $false }
  'foreign-task' {
    Register-ScheduledTask -TaskName LodestarKeeper -Action (New-ScheduledTaskAction -Execute cmd.exe) -User SYSTEM | Out-Null
  }
  'foreign-task-off' { Unregister-ScheduledTask -TaskName LodestarKeeper -Confirm:$false }
  'task' { # the triggers and limits of the worker task
    $t = Get-ScheduledTask LodestarKeeper
    @{ boot = @($t.Triggers | Where-Object { $_.CimClass.CimClassName -eq 'MSFT_TaskBootTrigger' }).Count
      event = @($t.Triggers | Where-Object { $_.CimClass.CimClassName -eq 'MSFT_TaskEventTrigger' }).Count
      limit = $t.Settings.ExecutionTimeLimit; state = "$($t.State)" } | ConvertTo-Json -Compress
  }
  default {
    . "$keeperCode\app\setup.ps1"
    $Action = $Do; $Chosen.agent = 'agent-user'
    $script:waiting = [Collections.Queue]@($Answers -split ',')
    function Get-Source([string]$stage) {
      $Chosen.commit = 'c0ffee' + '0' * 34; $Chosen.from = 'this checkout'
      Copy-Item $keeperCode "$stage\keeper" -Recurse
      "$stage\keeper"
    }
    function Read-Answer([string]$question) { $a = if ($script:waiting.Count) { $script:waiting.Dequeue() } else { '' }; Write-Host "$question $a"; $a }
    if ($Break) {
      $script:real = (Get-Item "function:$Break").ScriptBlock; $script:hits = 0
      Set-Item "function:$Break" { if ($Always -or -not ($script:hits++)) { throw 'broken on purpose' }; & $script:real @args }
    }
    Main
  }
}
