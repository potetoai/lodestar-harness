# KK2: what on this machine gives the agent's account more rights than those of a standard user.
# Reads only. The elevated install and update look at everything; with -Boot, as the keeper, it looks
# at the services alone. It judges as if the account were not in Administrators and reports that by
# itself. Output: JSON { items: [{ about, kind, path, text }], services: { name: command } }.
param([Parameter(Mandatory)][string]$AgentSid, [switch]$Boot)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = New-Object Text.UTF8Encoding $false
$sidType = [Security.Principal.SecurityIdentifier]
$items = New-Object Collections.ArrayList
$windir = $env:SystemRoot
$code = '\.(exe|com|scr|dll|sys|ocx|cpl|ps1|psm1|psd1|bat|cmd|vbs|vbe|js|jse|mjs|cjs|wsf|hta|msc|py|pyw|pl|rb|jar)$'

function Add-Finding([string]$about, [string]$kind, [string]$path, [string]$text) {
  [void]$items.Add([ordered]@{ about = $about; kind = $kind; path = $path; text = $text })
}

# --- who the agent is: its account and every group it is in
$groups = @{}
$machine = [ADSI]"WinNT://$env:COMPUTERNAME,computer"
[void]$machine.Children.SchemaFilter.Add('group')
foreach ($g in $machine.Children) {
  $sid = (New-Object $sidType ([byte[]]$g.objectSid.Value), 0).Value
  $groups[$sid] = @{ name = [string]$g.Name.Value; members = @(foreach ($m in @($g.psbase.Invoke('Members'))) {
    (New-Object $sidType ([byte[]](New-Object DirectoryServices.DirectoryEntry $m).objectSid.Value), 0).Value }) }
}
$agent = New-Object 'Collections.Generic.HashSet[string]'
# everyone, authenticated, interactive, batch, network, local, console, this organization, local account
foreach ($s in $AgentSid, 'S-1-1-0', 'S-1-5-11', 'S-1-5-4', 'S-1-5-3', 'S-1-5-2', 'S-1-2-0', 'S-1-2-1', 'S-1-5-15', 'S-1-5-113', 'S-1-5-32-545') { [void]$agent.Add($s) }
do {
  $more = $false
  foreach ($sid in $groups.Keys) { if (@($groups[$sid].members | Where-Object { $agent.Contains($_) }).Count -and $agent.Add($sid)) { $more = $true } }
} while ($more)
# Administrators, and groups that can become it: power users, account, server, print and backup operators, Hyper-V
$strong = 'S-1-5-32-544', 'S-1-5-32-547', 'S-1-5-32-548', 'S-1-5-32-549', 'S-1-5-32-550', 'S-1-5-32-551', 'S-1-5-32-578'
foreach ($sid in $strong) {
  if ($agent.Contains($sid) -and -not $Boot) { Add-Finding 'account' 'group' $groups[$sid].name "The agent's account is in the group $($groups[$sid].name). Take it out." }
}
[void]$agent.Remove('S-1-5-32-544')

# --- what the agent may do with a file or folder
$known = @{}
function Get-Rights([string]$path) {
  if ($known.ContainsKey($path)) { return $known[$path] }
  $sections = [Security.AccessControl.AccessControlSections]'Access, Owner'
  $acl = if ([IO.Directory]::Exists($path)) { [IO.Directory]::GetAccessControl($path, $sections) } else { [IO.File]::GetAccessControl($path, $sections) }
  $allow = 0; $deny = 0
  if ($agent.Contains($acl.GetOwner($sidType).Value)) { $allow = 0x40000 } # an owner can change the rights
  foreach ($r in $acl.GetAccessRules($true, $true, $sidType)) {
    if (([int]$r.PropagationFlags -band 2) -or -not $agent.Contains($r.IdentityReference.Value)) { continue }
    $m = [int]$r.FileSystemRights
    if ($m -band 0x10000000) { $m = $m -bor 0x1F01FF }
    if ($m -band 0x40000000) { $m = $m -bor 0x116 }
    if ($r.AccessControlType -eq 'Deny') { $deny = $deny -bor ($m -band -bnot $allow) } else { $allow = $allow -bor ($m -band -bnot $deny) }
  }
  $known[$path] = $allow
  $allow
}

# The file or folder through which the agent could put its own code at $path, or nothing.
$change = 0xD0000 # delete, change rights, take ownership
function Find-Hole([string]$path) {
  if ($path -match '^\\\\') { return $path } # another machine
  $path = [IO.Path]::GetFullPath($path)
  if ([IO.File]::Exists($path) -and ((Get-Rights $path) -band ($change -bor 0x6))) { return $path }
  $dir = [IO.Path]::GetDirectoryName($path)
  $need = $change -bor 0x42 # add a file, delete what is in it
  while ($dir) {
    $top = -not [IO.Path]::GetDirectoryName($dir)
    if ([IO.Directory]::Exists($dir)) {
      $rights = Get-Rights $dir
      if ($top) { $rights = $rights -band -bnot 0x10000 }
      if ($rights -band $need) { return $dir }
      $need = $change -bor 0x40
    } elseif ($top) { return } else {
      # Exists says no as well when the folder cannot be seen
      try { [void][IO.File]::GetAttributes($dir) } catch [UnauthorizedAccessException] { throw } catch {}
      $need = $change -bor 0x44 # make the missing folder
    }
    $dir = [IO.Path]::GetDirectoryName($dir)
  }
}
function Test-File([string]$about, [string]$path) {
  try { $hole = Find-Hole $path } catch { return Add-Finding $about 'not-checked' $path "${about}: not checked, cannot read the rights of $path." }
  if ($hole) { Add-Finding $about 'writable' $hole "${about}: ordinary users can change $hole, and it runs $path with higher rights. Take that right away, or remove the program." }
}

# --- which files a command runs
$places = @("$windir\System32", $windir) + @([Environment]::GetEnvironmentVariable('Path', 'Machine') -split ';' | Where-Object { $_ -match '^[A-Za-z]:\\' })
function Test-Name([string]$about, [string]$name, [string]$dir) { # a program without a folder
  if ($name -notmatch '\.\w+$') { $name += '.exe' }
  if ($dir -and [IO.File]::Exists([IO.Path]::Combine($dir, $name))) { return Test-File $about ([IO.Path]::Combine($dir, $name)) }
  foreach ($p in $places) {
    $file = [IO.Path]::Combine($p, $name)
    if ([IO.File]::Exists($file)) { return Test-File $about $file }
    try { $hole = Find-Hole $file } catch { return Test-File $about $file }
    if ($hole) { return Test-File $about $file }
  }
  Add-Finding $about 'not-checked' $name "${about}: not checked, its program $name was not found. Remove it if it is not used."
}
function Expand-Path([string]$text) {
  $text = [Environment]::ExpandEnvironmentVariables($text).Trim() -replace '^\\\?\?\\', '' -replace '^\\\\\?\\', ''
  $text -replace '^\\?SystemRoot\\', "$windir\" -replace '^\\?system32\\', "$windir\System32\"
}
function Test-Program([string]$about, [string]$path, [string]$dir) {
  $path = (Expand-Path $path).Trim('"') -replace '/', '\'
  if ($path -match '^([A-Za-z]:\\|\\\\)') { Test-File $about $path } elseif ($path) { Test-Name $about $path $dir }
}
function Test-Arguments([string]$about, [string]$text, [string]$dir) { # scripts and libraries named in the arguments
  $text = [Environment]::ExpandEnvironmentVariables($text)
  $dir = if ($dir) { [Environment]::ExpandEnvironmentVariables($dir).Trim('"') } else { "$windir\System32" }
  foreach ($m in [regex]::Matches($text, '"([^"]+)"|''([^'']+)''|([^\s"''=;]+)')) {
    $file = ($m.Groups[1].Value + $m.Groups[2].Value + $m.Groups[3].Value) -replace '/', '\' -replace ',[^\\,]*$', ''
    # a whole command in quotes: look inside
    if ($file -match '\s' -and $file -notmatch '^([A-Za-z]:\\|\\\\)[^:]*$' -and $file -ne $text) { Test-Arguments $about $file $dir; continue }
    if ($file -match '(?<![\w])([A-Za-z]:\\.*)$') { $file = $Matches[1] }
    if ($file -notmatch $code) { continue }
    if ($file -notmatch '^([A-Za-z]:\\|\\\\)') { if ($file -match '[:*?<>|]') { continue }; $file = [IO.Path]::Combine($dir, $file.TrimStart('\')) }
    Test-File $about $file
  }
}
function Test-Command([string]$about, [string]$line) {
  $line = Expand-Path $line
  if ($line -match '^"([^"]+)"(.*)$') { $rest = $Matches[2]; Test-Program $about $Matches[1]; return Test-Arguments $about $rest }
  # without quotes Windows tries the name up to each space
  $words = $line -split ' '
  for ($i = 0; $i -lt $words.Count; $i++) {
    $try = $words[0..$i] -join ' '
    foreach ($file in $try, "$try.exe") {
      if ($file -match '^[A-Za-z]:\\.' -and [IO.File]::Exists($file)) {
        Test-File $about $file
        return Test-Arguments $about (($words | Select-Object -Skip ($i + 1)) -join ' ')
      }
    }
    if ($i -lt $words.Count - 1 -and $try -match '^[A-Za-z]:\\.' -and $words[$i + 1] -notmatch '^[-/]') { Test-File $about "$try.exe" }
  }
  # not there or not visible: judge the first name that ends like a program
  for ($i = 0; $i -lt $words.Count; $i++) {
    $try = $words[0..$i] -join ' '
    if ($try -match '^[A-Za-z]:\\.' -and $try -match $code) { Test-File $about $try; return Test-Arguments $about (($words | Select-Object -Skip ($i + 1)) -join ' ') }
  }
  Test-Program $about $words[0]
  Test-Arguments $about (($words | Select-Object -Skip 1) -join ' ')
}

# --- services and drivers
$setup = 0x500D0000 # delete, change rights, take ownership, all, write
function Test-Service([string]$about, $key) { # who may give the service another program
  $what = "${about}: ordinary users can change its settings, and it runs with higher rights. Take that right away, or remove the program."
  try {
    foreach ($k in $key, $key.OpenSubKey('Parameters')) {
      if (-not $k) { continue }
      $acl = $k.GetAccessControl([Security.AccessControl.AccessControlSections]'Access, Owner')
      if ($agent.Contains($acl.GetOwner($sidType).Value)) { return Add-Finding $about 'writable' $k.Name $what }
      foreach ($r in $acl.GetAccessRules($true, $true, $sidType)) {
        if (([int]$r.PropagationFlags -band 2) -or $r.AccessControlType -eq 'Deny' -or -not $agent.Contains($r.IdentityReference.Value)) { continue }
        $change = $setup -bor 0x6 # set a value, add a key
        # Windows itself lets users add keys here; the program of this service is a value, which stays closed
        if ($k.Name -eq 'HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Services\embeddedmode\Parameters') { $change = $setup -bor 0x2 }
        if ([int]$r.RegistryRights -band $change) { return Add-Finding $about 'writable' $k.Name $what }
      }
    }
    $security = $key.OpenSubKey('Security') # without one the rights are those that Windows gives
    if (-not $security -or -not $security.GetValue('Security')) { return }
    $list = (New-Object Security.AccessControl.RawSecurityDescriptor ([byte[]]$security.GetValue('Security')), 0).DiscretionaryAcl
    if (-not $list) { return Add-Finding $about 'writable' 'service' $what }
    foreach ($r in $list) {
      if ($r.AceType -eq 'AccessAllowed' -and -not ([int]$r.AceFlags -band 8) -and $agent.Contains($r.SecurityIdentifier.Value) -and ($r.AccessMask -band ($setup -bor 0x2))) { return Add-Finding $about 'writable' 'service' $what }
    }
  } catch { Add-Finding $about 'not-checked' '' "${about}: not checked, cannot read who may change it." }
}
$services = [ordered]@{}
$key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SYSTEM\CurrentControlSet\Services')
foreach ($name in $key.GetSubKeyNames()) {
  $about = "service $name"
  try {
    $s = $key.OpenSubKey($name)
    $image = [string]$s.GetValue('ImagePath'); $start = $s.GetValue('Start')
    if (-not $Boot) { Test-Service $about $s } # also one that is off: who may change it can turn it on
    if (-not $image -or $start -eq 4) { continue }
    $services[$name] = "$image|?" # stays when the library cannot be read
    $dll = $app = $more = ''
    foreach ($k in $s, $s.OpenSubKey('Parameters')) { if ($k -and $k.GetValue('ServiceDll')) { $dll = [string]$k.GetValue('ServiceDll') } }
    # NSSM and srvany start the program that stands here
    if ($k -and $k.GetValue('Application')) { $app = [string]$k.GetValue('Application'); $more = [string]$k.GetValue('AppParameters'); $folder = [string]$k.GetValue('AppDirectory') }
    $services[$name] = "$image|$dll" + $(if ($app) { "|$app|$more|$folder" })
  } catch { Add-Finding $about 'not-checked' '' "${about}: not checked, cannot read its settings."; if (-not $services[$name]) { continue }; $dll = $app = '' }
  Test-Command $about $image
  if ($dll) { Test-Program $about $dll }
  if ($app) { Test-Program $about $app $folder; Test-Arguments $about $more $folder }
}

if (-not $Boot) {
  # --- tasks that run with other rights than the agent's
  function Get-Sid([string]$account) {
    if ($account -match '^S-1-') { return $account }
    try { (New-Object Security.Principal.NTAccount $account).Translate($sidType).Value } catch { $account }
  }
  function Test-Class([string]$about, [string]$id) {
    $class = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SOFTWARE\Classes\CLSID\$id")
    if (-not $class) { return } # cannot run
    foreach ($kind in 'InprocServer32', 'LocalServer32') {
      $server = $class.OpenSubKey($kind)
      if (-not $server -or -not $server.GetValue('')) { continue }
      if ($kind -eq 'LocalServer32') { Test-Command $about ([string]$server.GetValue('')) } else { Test-Program $about ([string]$server.GetValue('')) }
      $base = [string]$server.GetValue('CodeBase')
      if ($base) { Test-Program $about ($base -replace '^file:///', '' -replace '/', '\') }
      return
    }
    $app = [string]$class.GetValue('AppID')
    $settings = if ($app) { [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SOFTWARE\Classes\AppID\$app") }
    if ($settings -and $settings.GetValue('LocalService')) { return } # a service: checked above
    Add-Finding $about 'not-checked' $id "${about}: not checked, no program found for its class $id."
  }
  function Test-Folder($folder) {
    foreach ($t in $folder.GetTasks(1)) {
      $about = "task $($t.Path)"
      try {
        $d = $t.Definition; $p = $d.Principal
        if (-not $t.Enabled -or ($p.UserId -and (Get-Sid $p.UserId) -eq $AgentSid)) { continue }
        # for a group it runs as whoever is logged in
        if ($p.GroupId -and $p.RunLevel -ne 1 -and (Get-Sid $p.GroupId) -ne 'S-1-5-32-544') { continue }
        foreach ($a in $d.Actions) {
          if ($a.Type -eq 0) { Test-Program $about $a.Path ([string]$a.WorkingDirectory); Test-Arguments $about ([string]$a.Arguments) ([string]$a.WorkingDirectory) }
          elseif ($a.Type -eq 5) { Test-Class $about $a.ClassId }
        }
      } catch { Add-Finding $about 'not-checked' '' "${about}: not checked, cannot read it." }
    }
    foreach ($f in $folder.GetFolders(0)) { Test-Folder $f }
  }
  $scheduler = New-Object -ComObject Schedule.Service
  $scheduler.Connect()
  Test-Folder $scheduler.GetFolder('\')

  # --- the folders where every account looks for programs and modules
  foreach ($name in 'Path', 'PSModulePath') {
    foreach ($dir in "$([Environment]::GetEnvironmentVariable($name, 'Machine'))" -split ';') {
      $dir = $dir.Trim().Trim('"')
      if (-not $dir) { continue }
      $about = "machine variable $name"
      if ($dir -notmatch '^([A-Za-z]:|\\\\)') { Add-Finding $about 'not-checked' $dir "${about}: not checked, $dir is no whole path. Remove it."; continue }
      try { $hole = Find-Hole ([IO.Path]::Combine("$dir\", 'lodestar-none.dll')) } catch { Add-Finding $about 'not-checked' $dir "${about}: not checked, cannot read the rights of $dir."; continue }
      if ($hole) { Add-Finding $about 'writable' $hole "${about}: ordinary users can change $hole, and programs with higher rights look in $dir. Take that right away, or take the folder out of the variable." }
    }
  }

  # --- KK8: the owner's Telegram may not be open in the agent's account
  $profile_ = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$AgentSid")
  if ($profile_) {
    $home_ = [Environment]::ExpandEnvironmentVariables([string]$profile_.GetValue('ProfileImagePath'))
    if ((Test-Path -LiteralPath "$home_\AppData\Roaming\Telegram Desktop") -or @(Get-ChildItem "$home_\AppData\Local\Packages" -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match 'telegram|unigram' }).Count) {
      Add-Finding 'account' 'telegram' $home_ "Telegram for the desktop is, or was, in the agent's account. Log it out, remove it and its folder `"Telegram Desktop`"."
    }
  }

  # --- elevation
  function Get-Setting([string]$path, [string]$name) { $k = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($path); if ($k) { $k.GetValue($name) } }
  $policy = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
  $logon = 'SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
  if ((Get-Setting $policy 'EnableLUA') -ne 1) { Add-Finding 'elevation' 'setting' 'EnableLUA' 'User Account Control is off. Turn it on and restart.' }
  if ((Get-Setting $policy 'ConsentPromptBehaviorUser') -notin $null, 0, 1, 3) { Add-Finding 'elevation' 'setting' 'ConsentPromptBehaviorUser' 'Elevation does not ask a standard user for the password of an administrator.' }
  if ((Get-Setting 'SOFTWARE\Policies\Microsoft\Windows\Installer' 'AlwaysInstallElevated') -eq 1) { Add-Finding 'elevation' 'setting' 'AlwaysInstallElevated' 'Every user can install packages with full rights (AlwaysInstallElevated). Turn it off.' }
  $who = [string](Get-Setting $logon 'DefaultUserName')
  if ((Get-Setting $logon 'DefaultPassword') -and (Get-Sid $who) -ne $AgentSid) { Add-Finding 'elevation' 'setting' 'DefaultPassword' "The password of $who is stored readable for automatic logon. Turn that off." }
  if ([Environment]::GetEnvironmentVariable('NODE_OPTIONS', 'Machine')) { Add-Finding 'elevation' 'setting' 'NODE_OPTIONS' 'The machine variable NODE_OPTIONS would change how the keeper runs. Remove it.' }
  # with Windows containers the Docker engine gives its users full rights
  $docker = $groups.Keys | Where-Object { $groups[$_].name -eq 'docker-users' -and $agent.Contains($_) }
  if ($docker) {
    $state = try { (Get-WindowsOptionalFeature -Online -FeatureName Containers).State } catch { 'unknown' }
    if ("$state" -notin 'Disabled', 'DisabledWithPayloadRemoved') { Add-Finding 'account' 'group' 'docker-users' "The agent's account is in docker-users and Windows containers are on ($state): that equals administrator rights. Turn the Windows feature Containers off." }
  }
}
[ordered]@{ items = @($items); services = $services } | ConvertTo-Json -Depth 5 -Compress
