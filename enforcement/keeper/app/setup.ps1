# Installs, updates and removes the key keeper (KK13). The owner runs it in a PowerShell window opened
# as administrator. The window itself downloads it from main, so nothing in a folder of the agent runs:
#   & ([scriptblock]::Create((irm https://raw.githubusercontent.com/potetoai/Lodestar-harness/refs/heads/main/enforcement/keeper/app/setup.ps1))) install
# Actions: check (reads only: what would stop an install), install, update, uninstall.
# -Agent: the account that agents run in. -Commit: another merged commit than the newest.
param([string]$Action, [string]$Agent, [string]$Commit)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$Name = 'LodestarKeeper'
$User = 'lodestar-keeper'
$Repo = 'potetoai/Lodestar-harness'
$Root = "$env:ProgramFiles\$Name"
$EventLog = 'Microsoft-Windows-TaskScheduler/Operational'
$System32 = "$env:SystemRoot\System32"
$Chosen = @{ commit = $Commit; agent = $Agent } # filled in where nothing was given

# --- small helpers
function Read-Answer([string]$question) { Read-Host $question }
function Invoke-Tool([string]$exe) {
  $ErrorActionPreference = 'Continue'
  $out = & "$System32\$exe" @args 2>&1
  if ($LASTEXITCODE) { throw "$exe $($args -join ' '): $out" }
  $out
}
function Write-Text([string]$path, [string]$text) { [IO.File]::WriteAllText($path, $text) }
function Read-Json([string]$path) { [IO.File]::ReadAllText($path) | ConvertFrom-Json }
function Remove-Part([string]$part) { # a file or folder of the keeper itself
  if (-not $env:ProgramFiles -or $part -notmatch '^[a-z.]+$') { throw "Nothing to remove: $part" }
  if (Test-Path "$Root\$part") { Remove-Item -LiteralPath "$Root\$part" -Recurse -Force } # delete-ok: both halves of the path are checked above
}
function Set-Access([string]$path) { # nothing inherited: SYSTEM, administrators, then the given rights
  Invoke-Tool icacls.exe $path /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' | Out-Null
  foreach ($grant in $args) { Invoke-Tool icacls.exe $path /grant $grant | Out-Null }
  Invoke-Tool icacls.exe $path /setowner '*S-1-5-32-544' | Out-Null
}
function Get-Scheduler { $s = New-Object -ComObject Schedule.Service; $s.Connect(); $s.GetFolder('\') }
function Get-Task([string]$task) { try { (Get-Scheduler).GetTask("\$task") } catch { } }
function Get-Keeper { Get-LocalUser | Where-Object { $_.Name -eq $User } }
function New-Password {
  $bytes = New-Object byte[] 32
  [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
  [Convert]::ToBase64String($bytes) + 'aA1!'
}
function Add-Native { # two calls that PowerShell has no command for
  if (-not ('LodestarLsa' -as [type])) {
    Add-Type -TypeDefinition @'
using System; using System.ComponentModel; using System.Runtime.InteropServices; using System.Security.Principal;
public static class LodestarLsa {
  [StructLayout(LayoutKind.Sequential)] struct Str { public ushort Length, Max; public IntPtr Buffer; }
  [StructLayout(LayoutKind.Sequential)] struct Attr { public int Length; public IntPtr Root, Name; public int Flags; public IntPtr Descriptor, Quality; }
  [DllImport("advapi32.dll")] static extern int LsaOpenPolicy(IntPtr system, ref Attr a, int access, out IntPtr h);
  [DllImport("advapi32.dll")] static extern int LsaAddAccountRights(IntPtr h, byte[] sid, Str[] rights, int n);
  [DllImport("advapi32.dll")] static extern int LsaRemoveAccountRights(IntPtr h, byte[] sid, [MarshalAs(UnmanagedType.U1)] bool all, Str[] rights, int n);
  [DllImport("advapi32.dll")] static extern int LsaClose(IntPtr h);
  [DllImport("advapi32.dll")] static extern int LsaNtStatusToWinError(int s);
  [DllImport("ntdll.dll")] static extern int RtlAdjustPrivilege(int privilege, bool on, bool thread, out bool was);
  [DllImport("ntdll.dll")] static extern int NtUnloadKey2(ref Attr key, uint flags);
  public static int Unload(string key) { // the registry of an account that is being removed, also when a service still holds it
    bool was; RtlAdjustPrivilege(17, true, false, out was); RtlAdjustPrivilege(18, true, false, out was); // backup, restore
    string name = "\\Registry\\User\\" + key;
    var s = new Str { Length = (ushort)(name.Length * 2), Max = (ushort)(name.Length * 2 + 2), Buffer = Marshal.StringToHGlobalUni(name) };
    IntPtr p = Marshal.AllocHGlobal(Marshal.SizeOf(typeof(Str)));
    try {
      Marshal.StructureToPtr(s, p, false);
      var a = new Attr(); a.Length = Marshal.SizeOf(typeof(Attr)); a.Name = p; a.Flags = 0x40;
      return NtUnloadKey2(ref a, 1);
    } finally { Marshal.FreeHGlobal(p); Marshal.FreeHGlobal(s.Buffer); }
  }
  public static void Set(string account, string right, bool add) {
    var id = new SecurityIdentifier(account); var sid = new byte[id.BinaryLength]; id.GetBinaryForm(sid, 0);
    var a = new Attr(); a.Length = Marshal.SizeOf(typeof(Attr)); IntPtr h;
    int e = LsaNtStatusToWinError(LsaOpenPolicy(IntPtr.Zero, ref a, 0x811, out h)); if (e != 0) throw new Win32Exception(e);
    var s = new Str { Length = (ushort)(right.Length * 2), Max = (ushort)(right.Length * 2 + 2), Buffer = Marshal.StringToHGlobalUni(right) };
    try {
      e = LsaNtStatusToWinError(add ? LsaAddAccountRights(h, sid, new[] { s }, 1) : LsaRemoveAccountRights(h, sid, false, new[] { s }, 1));
      if (e != 0 && !(e == 2 && !add)) throw new Win32Exception(e);
    } finally { Marshal.FreeHGlobal(s.Buffer); LsaClose(h); }
  }
}
'@
  }
}
function Set-Right([string]$sid, [bool]$add) { # "log on as a batch job", for this account alone
  Add-Native
  [LodestarLsa]::Set($sid, 'SeBatchLogonRight', $add)
}

# --- the code: a commit that is part of main, downloaded into a folder only administrators can write
function Get-Merge([string]$commit, $pulls) { # the merge itself: not a commit inside a branch, not a direct push to main
  $pull = @($pulls | Where-Object { $_.merge_commit_sha -eq $commit -and $_.merged_at -and $_.base.ref -eq 'main' })
  if ($pull.Count -ne 1) { throw "Commit $commit is not the merge of a pull request into main. Give -Commit with the commit of a merge, and find out how this one got there." }
  "pull request $($pull[0].number), `"$($pull[0].title -replace '[^\x20-\x7e]', '?')`""
}
function Confirm-Source([string]$question) { # KK13: what it is, before the yes
  Write-Host "Commit: $($Chosen.commit)`nFrom: $($Chosen.from)`nCompare the commit with the merged pull request on GitHub, on your phone."
  Read-Answer $question
}
function Get-Source([string]$stage) {
  $api = "https://api.github.com/repos/$Repo"
  $main = (Invoke-RestMethod "$api/git/ref/heads/main").object.sha
  if (-not $Chosen.commit) { $Chosen.commit = $main }
  if ($Chosen.commit -notmatch '^[0-9a-f]{40}$') { throw 'Give the whole commit: 40 characters.' }
  if ((Invoke-RestMethod "$api/compare/$($Chosen.commit)...$main").status -notin 'ahead', 'identical') { throw "Commit $($Chosen.commit) is not merged into main." }
  $Chosen.from = Get-Merge $Chosen.commit (Invoke-RestMethod "$api/commits/$($Chosen.commit)/pulls")
  Invoke-WebRequest -UseBasicParsing "https://codeload.github.com/$Repo/zip/$($Chosen.commit)" -OutFile "$stage\source.zip"
  Expand-Archive "$stage\source.zip" "$stage\source"
  (Get-ChildItem "$stage\source" -Directory | Select-Object -First 1).FullName + '\enforcement\keeper'
}
function New-App([string]$source, [string]$app, [string]$sid) { # KK5: checked where they will run
  New-Item -ItemType Directory $app | Out-Null
  Set-Access $app "*${sid}:(OI)(CI)RX"
  Copy-Item "$source\app\*" $app -Recurse -Exclude postgres
  $programs = Read-Json "$source\programs.json"
  Invoke-WebRequest -UseBasicParsing $programs.node.url -OutFile "$app\node.exe"
  if ((Get-FileHash "$app\node.exe" -Algorithm SHA256).Hash -ne $programs.node.sha256) { throw 'node.exe has a wrong checksum.' }
  Invoke-WebRequest -UseBasicParsing $programs.postgres.url -OutFile "$app\postgres.tgz"
  $sha = [Convert]::ToBase64String([Security.Cryptography.SHA512]::Create().ComputeHash([IO.File]::ReadAllBytes("$app\postgres.tgz")))
  if ($sha -ne $programs.postgres.sha512) { throw 'The package postgres has a wrong checksum.' }
  New-Item -ItemType Directory "$app\postgres" | Out-Null
  Invoke-Tool tar.exe -xzf "$app\postgres.tgz" --strip-components=1 -C "$app\postgres" | Out-Null
}

# --- the machine (KK2 a)
function Test-Machine([string]$source, [string]$sid) {
  $found = & "$source\app\check.ps1" -AgentSid $sid | ConvertFrom-Json
  $items = @($found.items | ForEach-Object { $_.text } | Select-Object -Unique)
  if ($items.Count) { Write-Host "`nFound on this machine:"; $items | ForEach-Object { Write-Host " - $_" } } else { Write-Host 'Machine check: nothing found.' }
  Write-Host 'Not visible from here: a login to Telegram in a browser of that account. Your Telegram may not be logged in there.'
  if (@($found.services.psobject.Properties).Count -eq 0) { throw 'The services could not be checked.' }
  if ($items.Count -and $Action -ne 'check') { throw 'The machine is not safe for the keeper yet. Nothing was changed. Fix the points above first.' }
  $found
}
function Get-AgentSid {
  if (-not $Chosen.agent) { $Chosen.agent = Read-Answer 'Name of the account that agents run in' }
  $a = Get-LocalUser | Where-Object { $_.Name -eq $Chosen.agent }
  if (-not $a) { throw "No local account $($Chosen.agent)." }
  $a.SID.Value
}
function Save-Machine([string]$app, [string]$agentSid, [string]$sid, $found, [bool]$logWasOn) {
  $group = (New-Object Security.Principal.SecurityIdentifier 'S-1-5-32-544').Translate([Security.Principal.NTAccount]).Value -replace '^.*\\', ''
  $quick = & "$app\node.exe" "$app\machine.mjs" $group | ConvertFrom-Json
  if (-not $quick.administrators) { throw 'The administrators could not be read.' }
  Write-Text "$Root\machine.json" ([ordered]@{ commit = $Chosen.commit; agent = $agentSid; keeper = $sid; adminGroup = $group; logWasOn = $logWasOn; quick = $quick; services = $found.services } | ConvertTo-Json -Depth 6)
  # for the check in the agent's session
  $names = @([ADSI]"WinNT://$env:COMPUTERNAME/$group,group" | ForEach-Object { $_.psbase.Invoke('Members') } | ForEach-Object { (New-Object DirectoryServices.DirectoryEntry $_).Name.Value })
  Write-Text "$Root\about.json" (@{ commit = $Chosen.commit; accounts = @($User) + $names } | ConvertTo-Json)
  Invoke-Tool icacls.exe "$Root\about.json" /inheritance:r /grant:r "*S-1-5-32-544:F" "*${agentSid}:R" | Out-Null
}

# --- the tasks
function Register-Tasks([string]$agentSid, [string]$sid, [string]$password) {
  $service = New-Object -ComObject Schedule.Service
  $service.Connect()
  $folder = $service.GetFolder('\')
  $query = "<QueryList><Query Id='0' Path='$EventLog'><Select Path='$EventLog'>*[System[EventID=201]] and *[EventData[Data[@Name='TaskName']='\$Name']] and *[EventData[Data[@Name='ResultCode']!='0']]</Select></Query></QueryList>"
  # The agent may start only the starter: who may start a task may also end it (KK11).
  foreach ($t in @{ name = $Name; path = "$Root\app\node.exe"; arguments = "`"$Root\app\main.mjs`""; limit = 'PT0S'; who = $sid },
    @{ name = "${Name}Start"; path = "$System32\schtasks.exe"; arguments = "/run /tn $Name"; limit = 'PT1M'; who = $agentSid }) {
    $task = $service.NewTask(0)
    $task.Settings.MultipleInstances = 1 # queue: no start is lost
    $task.Settings.ExecutionTimeLimit = $t.limit
    $task.Settings.DisallowStartIfOnBatteries = $false
    $task.Settings.StopIfGoingOnBatteries = $false
    $task.Settings.Priority = 5
    $task.Principal.RunLevel = 0
    if ($t.name -eq $Name) {
      [void]$task.Triggers.Create(8) # at boot
      $task.Triggers.Create(0).Subscription = $query # after a run that did not end well
    }
    $a = $task.Actions.Create(0)
    $a.Path = $t.path; $a.Arguments = $t.arguments; $a.WorkingDirectory = "$Root\app"
    [void]$folder.RegisterTaskDefinition($t.name, $task, 6, $User, $password, 1, "O:BAG:BAD:P(A;;FA;;;SY)(A;;FA;;;BA)(A;;FRFX;;;$($t.who))")
  }
}
function Wait-Keeper([int]$seconds) { # true when the worker ended
  for ($end = (Get-Date).AddSeconds($seconds); (Get-Date) -lt $end; Start-Sleep -Milliseconds 300) {
    if ((Get-Task $Name).State -notin 2, 4) { return $true }
  }
  $false
}
function Test-Keeper { # one run, with the check of the services
  if (Test-Path "$Root\work\state.json") { # what an older run found does not count
    $state = Read-Json "$Root\work\state.json"
    if ($state.check) { $state.check.ok = $false; Write-Text "$Root\work\state.json" ($state | ConvertTo-Json -Depth 6) }
  }
  [void](Get-Task $Name).Run($null)
  Start-Sleep 1
  if (-not (Wait-Keeper 120)) { return } # it has work, so it runs
  $result = (Get-Task $Name).LastTaskResult
  $state = if (Test-Path "$Root\work\state.json") { Read-Json "$Root\work\state.json" }
  if ($result -ne 0 -or -not $state.check.ok) {
    if (Test-Path "$Root\work\log.txt") { Get-Content "$Root\work\log.txt" -Tail 5 | Write-Host }
    throw "The keeper does not run (result $result)."
  }
}

# --- end the work of the keeper, for an update or uninstall
function Get-Records { foreach ($f in Get-ChildItem "$Root\work\records" -Filter *.json -ErrorAction SilentlyContinue) { $r = Read-Json $f.FullName; $r | Add-Member file $f.FullName; $r } }
function Close-Keeper([string]$sid) { # the caller removes "closing" when it stops before it changed something
  $busy = 'A write to production is running. Nothing was changed. Try again when it has ended.'
  $task = Get-Task $Name
  if ($task -and $task.State -eq 4 -and @(Get-Records | Where-Object { $_.state -eq 'running' -and $_.asks }).Count) { throw $busy }
  Write-Text "$Root\closing" ''
  if ($task -and $task.Enabled) {
    # this run ends the waiting requests and finds writes that were cut off
    if ($task.State -notin 2, 4) { [void]$task.Run($null); Start-Sleep 1 }
    if (-not (Wait-Keeper 150)) { throw $busy }
  }
  Stop-Rest $sid # that run may have failed: nothing of a write goes on behind it
  foreach ($r in Get-Records | Where-Object { ($_.state -eq 'unknown' -and -not $_.reported) -or ($_.state -eq 'running' -and $_.asks) }) {
    Write-Host "A write was cut off, its result is unknown. Check production: $($r.project) / $($r.job) #$($r.hash.Substring(0, 12))"
    Write-Text $r.file ([IO.File]::ReadAllText($r.file) -replace '"reported":false', '"reported":true')
  }
}
function Set-Enabled([bool]$on) { foreach ($n in $Name, "${Name}Start") { $t = Get-Task $n; if ($t) { $t.Enabled = $on } } }

# --- the three actions
function Assert-Ours { # KK13: only what this program made
  if (-not (Test-Path "$Root\machine.json")) { throw "The keeper is not installed in $Root." }
  if ((Get-Acl $Root).GetOwner([Security.Principal.SecurityIdentifier]).Value -notin 'S-1-5-32-544', 'S-1-5-18') { throw "$Root belongs to another account." }
  $m = Read-Json "$Root\machine.json"
  $k = Get-Keeper
  if ($k -and $k.SID.Value -ne $m.keeper) { throw "The account $User is not the one this program made." }
  $m
}
function Stop-Rest([string]$sid) { # what still runs in the account of the keeper
  foreach ($p in Get-CimInstance Win32_Process) {
    try { if ((Invoke-CimMethod $p GetOwnerSid).Sid -eq $sid) { Stop-Process -Id $p.ProcessId -Force } } catch { } # it ended by itself
  }
}
function Remove-Everything([string]$sid, [bool]$logWasOn) {
  $left = ''
  $folder = Get-Scheduler
  foreach ($n in "${Name}Start", $Name) { if (Get-Task $n) { $folder.DeleteTask($n, 0) } }
  if ($sid) {
    Stop-Rest $sid
    Set-Right $sid $false
    for ($i = 0; $i -lt 20; $i++) { # Windows unloads the profile some seconds after the last run
      $old = Get-CimInstance Win32_UserProfile -Filter "SID='$sid'"
      if (-not $old) { $left = ''; break }
      $left = $old.LocalPath
      try { $old | Remove-CimInstance } catch {
        if ($i -ge 5) { foreach ($hive in "${sid}_Classes", $sid) { [void][LodestarLsa]::Unload($hive) } } # the Task Scheduler can keep it loaded
        Start-Sleep 2
      }
    }
    if (Get-Keeper) { Remove-LocalUser -Name $User }
  }
  if (-not $logWasOn) { Invoke-Tool wevtutil.exe set-log $EventLog /enabled:false | Out-Null }
  if (-not $env:ProgramFiles) { throw "No Program Files folder." }
  if (Test-Path $Root) { Remove-Item -LiteralPath $Root -Recurse -Force } # delete-ok: $Root is a fixed name below Program Files, checked above
  if ($left) { throw "All is removed but the profile folder $left, which Windows still uses. Restart the machine and delete that folder." }
}

function Install-Keeper([string]$stage) {
  if (Test-Path $Root) { throw "$Root exists already." }
  if (Get-Keeper) { throw "An account $User exists already." }
  foreach ($n in $Name, "${Name}Start") { if (Get-Task $n) { throw "A task $n exists already." } }
  $agentSid = Get-AgentSid
  $source = Get-Source $stage
  $found = Test-Machine $source $agentSid
  if ((Confirm-Source "Install the keeper from this commit for the account $($Chosen.agent)? Type yes") -ne 'yes') { throw 'Nothing was installed.' }
  $logWasOn = [bool]((Invoke-Tool wevtutil.exe get-log $EventLog) -match '^enabled:\s*true')
  $sid = ''
  try {
    $password = New-Password
    New-LocalUser -Name $User -Password (ConvertTo-SecureString $password -AsPlainText -Force) -PasswordNeverExpires -UserMayNotChangePassword -Description 'Lodestar key keeper' | Out-Null
    $sid = (Get-Keeper).SID.Value
    Set-Right $sid $true
    New-Item -ItemType Directory $Root | Out-Null
    Set-Access $Root "*${sid}:(RX)" "*${sid}:(OI)(NP)(IO)R" "*${agentSid}:(RX)"
    foreach ($d in 'keys', 'work', 'inbox', 'outbox') { New-Item -ItemType Directory "$Root\$d" | Out-Null }
    Set-Access "$Root\keys" "*${sid}:(OI)(CI)R"
    Set-Access "$Root\work" "*${sid}:(OI)(CI)M"
    Set-Access "$Root\outbox" "*${sid}:(OI)(CI)M" "*${agentSid}:(OI)(CI)RX"
    Set-Access "$Root\inbox" "*${sid}:(OI)(CI)M" "*${agentSid}:(RX,WD,AD)" "*${agentSid}:(OI)(CI)(IO)M"
    # a folder that is not empty cannot be turned into a link, and only administrators can delete this file
    Write-Text "$Root\inbox\.keep" ''
    Invoke-Tool icacls.exe "$Root\inbox\.keep" /inheritance:r /grant '*S-1-5-32-544:F' | Out-Null
    New-App $source "$Root\app" $sid
    Write-Text "$Root\work\log.txt" "$([DateTime]::UtcNow.ToString('o')) installed`n"
    # the project "test" has a made-up key: with it the probe and a real press work before any real key is in
    Write-Text "$Root\keys\test.json" '{"main":"made-up-key-for-tests"}'
    $jobs = '{"read":{"type":"test-read","key":"main","fields":["ok"],"args":{"name":{"format":"name"},"ms":{"format":"number","optional":true}}},"write":{"type":"test-write","key":"main","target":"nothing, this is a test","fields":["ok"],"args":{"name":{"format":"name"}}}}'
    Write-Text "$Root\config.json" "{`"language`":`"vi`",`"owner`":0,`"projects`":{`"test`":{`"jobs`":$jobs}}}"
    Save-Machine "$Root\app" $agentSid $sid $found $logWasOn
    Invoke-Tool wevtutil.exe set-log $EventLog /enabled:true | Out-Null
    Register-Tasks $agentSid $sid $password
    Test-Keeper
  } catch {
    $why = $_
    Write-Host 'The install failed; what it made is removed again.'
    try { Remove-Everything $sid $logWasOn } catch { Write-Host $_ }
    throw $why
  }
  Write-Host "Installed: commit $($Chosen.commit). Next, in this window: & '$Root\app\node.exe' '$Root\app\admin.mjs' bot"
}

function Switch-App([string]$from, [string]$to) { # each rename is one step for Windows
  if (Test-Path "$Root\app") { Rename-Item -LiteralPath "$Root\app" $to }
  Rename-Item -LiteralPath "$Root\$from" 'app'
}
function Enter-Tasks([string]$agentSid, [string]$sid) { # a new password each time: the old one is known to nobody
  $password = New-Password
  Set-LocalUser -Name $User -Password (ConvertTo-SecureString $password -AsPlainText -Force)
  Register-Tasks $agentSid $sid $password
}
function Update-Keeper([string]$stage) {
  $m = Assert-Ours
  if (-not (Get-Keeper)) { throw "The account $User is gone. Uninstall first." }
  $source = Get-Source $stage
  $found = Test-Machine $source $m.agent
  if ((Confirm-Source "Update the keeper from commit $($m.commit) to this one? Type yes") -ne 'yes') { throw 'Nothing was changed.' }
  Remove-Part 'app.new'; Remove-Part 'app.bad'
  New-App $source "$Root\app.new" $m.keeper
  $ready = $false
  try {
    Close-Keeper $m.keeper
    # what an update that was cut off left behind
    if (Test-Path "$Root\app.old") { Remove-Part 'app'; Rename-Item -LiteralPath "$Root\app.old" 'app' }
    if (Test-Path "$Root\machine.old.json") { Move-Item -LiteralPath "$Root\machine.old.json" "$Root\machine.json" -Force; $m = Read-Json "$Root\machine.json" }
    Copy-Item -LiteralPath "$Root\machine.json" "$Root\machine.old.json"
    $ready = $true
  } finally { if (-not $ready) { Remove-Part 'closing' } } # also after Ctrl-C
  try {
    Set-Enabled $false
    Switch-App 'app.new' 'app.old'
    Save-Machine "$Root\app" $m.agent $m.keeper $found $m.logWasOn
    Enter-Tasks $m.agent $m.keeper
    Remove-Part 'closing'
    Test-Keeper
  } catch {
    $why = $_
    try {
      Write-Text "$Root\closing" ''
      Set-Enabled $false
      if (-not (Wait-Keeper 60)) { throw 'The keeper does not end.' }
      if (Test-Path "$Root\app.old") { Switch-App 'app.old' 'app.bad' }
      Move-Item -LiteralPath "$Root\machine.old.json" "$Root\machine.json" -Force
      Enter-Tasks $m.agent $m.keeper
      Remove-Part 'closing'
      Test-Keeper
    } catch {
      Write-Text "$Root\closing" ''
      Set-Enabled $false
      throw "The update failed ($why) and the old version could not be started ($_). The keeper is off; keys and records are kept. Run the update again."
    }
    Remove-Part 'app.new'; Remove-Part 'app.bad'
    throw "The update failed ($why). The old version works, keys and records are kept."
  }
  Remove-Part 'app.old'
  Remove-Part 'machine.old.json'
  Write-Host "Updated to commit $($Chosen.commit)."
}

function Uninstall-Keeper {
  $m = Assert-Ours
  $keys = @(Get-ChildItem "$Root\keys" -Filter *.json | ForEach-Object { $_.BaseName }) -join ', '
  if ((Read-Answer "This deletes the keeper and its keys ($keys). Type DELETE") -cne 'DELETE') { throw 'Nothing was removed.' }
  $ready = $false
  try { Close-Keeper $m.keeper; $ready = $true } finally { if (-not $ready) { Remove-Part 'closing' } }
  Remove-Everything $m.keeper $m.logWasOn
  Write-Host 'Removed.'
}

function Main {
  # for this window alone: Windows does not run check.ps1 and its own modules in script form otherwise
  Set-ExecutionPolicy -Scope Process Bypass -Force -ErrorAction SilentlyContinue
  $me = New-Object Security.Principal.WindowsPrincipal ([Security.Principal.WindowsIdentity]::GetCurrent())
  if (-not $me.IsInRole([Security.Principal.SecurityIdentifier]'S-1-5-32-544')) { throw 'Open PowerShell as administrator first.' }
  if (-not [Environment]::Is64BitProcess) { throw 'Open the 64-bit PowerShell.' }
  if ($Action -notin 'check', 'install', 'update', 'uninstall') { throw 'Say what to do: check, install, update or uninstall.' }
  $stage = "$env:ProgramFiles\$Name.$([guid]::NewGuid().ToString('N').Substring(0, 8))"
  New-Item -ItemType Directory $stage | Out-Null
  $temp = $env:TEMP, $env:TMP
  $env:TEMP = $env:TMP = $stage # what PowerShell compiles here is out of the agent's reach too
  try {
    switch ($Action) {
      'check' { $sid = Get-AgentSid; [void](Test-Machine (Get-Source $stage) $sid) }
      'install' { Install-Keeper $stage }
      'update' { Update-Keeper $stage }
      'uninstall' { Uninstall-Keeper }
    }
  } finally {
    $env:TEMP, $env:TMP = $temp
    Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
  }
}
if ($MyInvocation.InvocationName -ne '.') { Main }
