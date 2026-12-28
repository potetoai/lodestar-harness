# Spike only, made-up key. Makes the keeper account, its folders and its task.
# Runs elevated. -AgentUser is the account that may ask for a job.
param([Parameter(Mandatory)][string]$AgentUser)
$ErrorActionPreference = 'Stop'
$keeper = 'ldst-keeper'
$root = Join-Path $env:ProgramFiles 'LodestarKeeperSpike'
if (Test-Path -LiteralPath $root) { throw "$root exists" }

function Invoke-Icacls {
  $out = & icacls.exe @args 2>&1
  if ($LASTEXITCODE) { throw "icacls $args : $out" }
}

# A random password that nobody sees: only the Task Scheduler keeps it.
$bytes = New-Object byte[] 32
$rng = [Security.Cryptography.RandomNumberGenerator]::Create()
$rng.GetBytes($bytes)
$password = [Convert]::ToBase64String($bytes) + 'aA1!'
$secure = ConvertTo-SecureString $password -AsPlainText -Force
New-LocalUser -Name $keeper -Password $secure -PasswordNeverExpires -UserMayNotChangePassword | Out-Null
$agentSid = (Get-LocalUser -Name $AgentUser).SID.Value
$keeperSid = (Get-LocalUser -Name $keeper).SID.Value

# Program Files: only administrators can make a folder there, so nobody can
# make this one first and stay its owner.
New-Item -ItemType Directory -Path $root | Out-Null
Invoke-Icacls $root /inheritance:r /grant '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' "*${keeperSid}:(RX)" "*${agentSid}:(RX)"
foreach ($name in 'app', 'keys', 'log', 'inbox', 'bare', 'outbox') {
  New-Item -ItemType Directory -Path (Join-Path $root $name) | Out-Null
  Invoke-Icacls (Join-Path $root $name) /inheritance:r /grant '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F'
}
Invoke-Icacls "$root\app" /grant "*${keeperSid}:(OI)(CI)RX"
Invoke-Icacls "$root\keys" /grant "*${keeperSid}:(OI)(CI)R"
Invoke-Icacls "$root\log" /grant "*${keeperSid}:(OI)(CI)M"
Invoke-Icacls "$root\outbox" /grant "*${keeperSid}:(OI)(CI)M" "*${agentSid}:(OI)(CI)RX"
# "bare" is an inbox without a fixed file: the probe tries to turn both into a junction.
foreach ($name in 'inbox', 'bare') {
  Invoke-Icacls "$root\$name" /grant "*${keeperSid}:(OI)(CI)M" "*${agentSid}:(RX,WD,AD)" "*${agentSid}:(OI)(CI)(IO)M"
}
Set-Content -LiteralPath "$root\inbox\.keep" -Value 'keeps this folder from becoming a link'
Invoke-Icacls "$root\inbox\.keep" /inheritance:r /grant '*S-1-5-32-544:F'

Copy-Item -LiteralPath (Get-Command node.exe).Source -Destination "$root\app\node.exe"
Copy-Item -LiteralPath "$PSScriptRoot\keeper.mjs" -Destination "$root\app\keeper.mjs"
Set-Content -LiteralPath "$root\keys\made-up.txt" -Value 'MADE-UP-KEY-0123456789' -NoNewline

$service = New-Object -ComObject Schedule.Service
$service.Connect()
$task = $service.NewTask(0)
$task.Settings.MultipleInstances = 1            # queue: a request during a run is not lost
$task.Settings.ExecutionTimeLimit = 'PT45M'
$task.Settings.DisallowStartIfOnBatteries = $false
$task.Settings.StopIfGoingOnBatteries = $false
$task.Settings.Priority = 5
$task.Principal.RunLevel = 0
$action = $task.Actions.Create(0)
$action.Path = "$root\app\node.exe"
$action.Arguments = "`"$root\app\keeper.mjs`""
$action.WorkingDirectory = "$root\app"
# The worker: only the keeper may start it, so the agent cannot end a running job.
$sddl = "O:BAG:BAD:P(A;;FA;;;SY)(A;;FA;;;BA)(A;;FRFX;;;$keeperSid)"
$folder = $service.GetFolder('\')
$folder.RegisterTaskDefinition('LodestarKeeperSpike', $task, 2, $keeper, $password, 1, $sddl) | Out-Null
# The starter: the agent may start it; all it does is start the worker.
$action.Path = "$env:SystemRoot\System32\schtasks.exe"
$action.Arguments = '/run /tn LodestarKeeperSpike'
$sddl = "O:BAG:BAD:P(A;;FA;;;SY)(A;;FA;;;BA)(A;;FRFX;;;$agentSid)"
$folder.RegisterTaskDefinition('LodestarKeeperSpikeStart', $task, 2, $keeper, $password, 1, $sddl) | Out-Null
"made: $keeper, $root, tasks LodestarKeeperSpike and LodestarKeeperSpikeStart"
