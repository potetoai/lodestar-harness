# Spike only: what starts a task again after its process was killed, and what is left of its children.
$ErrorActionPreference = 'Stop'
$pw = [guid]::NewGuid().ToString() + 'aA1!'
New-LocalUser -Name crash-keeper -Password (ConvertTo-SecureString $pw -AsPlainText -Force) | Out-Null
Add-LocalGroupMember -SID S-1-5-32-545 -Member crash-keeper
$sid = (Get-LocalUser crash-keeper).SID.Value
New-Item -ItemType Directory C:\crash\out | Out-Null
icacls.exe C:\crash\out /grant "*${sid}:(OI)(CI)M" | Out-Null
Copy-Item (Get-Command node.exe).Source C:\crash\node.exe
Copy-Item "$PSScriptRoot\crash-worker.mjs" C:\crash\
& "$PSScriptRoot\rights.ps1" -Users crash-keeper | Out-Null
wevtutil.exe set-log Microsoft-Windows-TaskScheduler/Operational /enabled:true
$service = New-Object -ComObject Schedule.Service
$service.Connect()
$folder = $service.GetFolder('\')
function Add-Task($name, $arguments, $restart, $trigger) {
  $t = $service.NewTask(0)
  $t.Settings.MultipleInstances = 1
  $t.Settings.ExecutionTimeLimit = 'PT0S'
  $t.Settings.DisallowStartIfOnBatteries = $false
  $t.Settings.StopIfGoingOnBatteries = $false
  if ($restart) { $t.Settings.RestartCount = 3; $t.Settings.RestartInterval = 'PT1M' }
  if ($trigger -eq 'boot') { $t.Triggers.Create(8) | Out-Null }
  if ($trigger -eq 'event') {
    $e = $t.Triggers.Create(0)
    $e.Subscription = "<QueryList><Query Id='0' Path='Microsoft-Windows-TaskScheduler/Operational'><Select Path='Microsoft-Windows-TaskScheduler/Operational'>*[System[EventID=201]] and *[EventData[Data[@Name='TaskName']='\crash-$name']] and *[EventData[Data[@Name='ResultCode']!='0']]</Select></Query></QueryList>"
  }
  $a = $t.Actions.Create(0)
  $a.Path = 'C:\crash\node.exe'
  $a.Arguments = "C:\crash\crash-worker.mjs $arguments"
  $sddl = "O:BAG:BAD:P(A;;FA;;;SY)(A;;FA;;;BA)(A;;FRFX;;;$sid)"
  $folder.RegisterTaskDefinition("crash-$name", $t, 2, 'crash-keeper', $pw, 1, $sddl) | Out-Null
}
Add-Task 'restart' 'restart' $true ''
Add-Task 'event' 'event' $false 'event'
Add-Task 'watched' 'watched' $false ''
Add-Task 'watch' 'watched watch' $false ''
Add-Task 'boot' 'boot' $false 'boot'
$names = 'restart', 'event', 'watched'
foreach ($n in $names) { schtasks.exe /run /tn "crash-$n" }
$end = (Get-Date).AddSeconds(45)
while ((Get-Date) -lt $end -and @($names | Where-Object { Test-Path "C:\crash\out\$_.grandchild" }).Count -lt 3) { Start-Sleep -Milliseconds 300 }
Start-Sleep 3
foreach ($n in $names) {
  taskkill.exe /f /pid (Get-Content "C:\crash\out\$n.first")
  "killed $n $((Get-Date).ToUniversalTime().ToString('o'))"
}
Start-Sleep 3
$now = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
foreach ($n in $names) {
  foreach ($r in 'child', 'grandchild') { "$n ${r}: last sign of life $($now - [long](Get-Content "C:\crash\out\$n.$r")) ms ago" }
}
$end = (Get-Date).AddSeconds(100)
while ((Get-Date) -lt $end -and @($names | Where-Object { Select-String -Quiet AGAIN "C:\crash\out\$_.log" }).Count -lt 3) { Start-Sleep 1 }
foreach ($n in $names) {
  "--- $n"
  Get-Content "C:\crash\out\$n.log"
  "result $((Get-ScheduledTaskInfo "crash-$n").LastTaskResult)"
}
Get-WinEvent -LogName Microsoft-Windows-TaskScheduler/Operational -MaxEvents 300 |
  Where-Object { $_.Id -in 201, 203, 111, 329 -and $_.Message -match 'crash-' } |
  Select-Object -First 8 | ForEach-Object { "event $($_.Id): $($_.Message)" }
'--- boot trigger: end the Task Scheduler service'
"boot task ran before: $(Test-Path C:\crash\out\boot.first)"
$old = (Get-CimInstance Win32_Service -Filter "Name='Schedule'").ProcessId
taskkill.exe /f /pid $old
for ($i = 0; $i -lt 90 -and -not (Test-Path C:\crash\out\boot.first); $i++) {
  Start-Sleep 1
  if ($i -eq 20) { try { Start-Service Schedule } catch { "start: $_" } }
}
"service process $old -> $((Get-CimInstance Win32_Service -Filter "Name='Schedule'").ProcessId); boot task ran: $(Test-Path C:\crash\out\boot.first) after $i s"
exit 0
