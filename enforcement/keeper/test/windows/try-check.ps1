$ErrorActionPreference = 'Stop'
New-LocalUser -Name agent-user -Password (ConvertTo-SecureString ([guid]::NewGuid().ToString() + 'aA1!') -AsPlainText -Force) | Out-Null
Add-LocalGroupMember -SID S-1-5-32-545 -Member agent-user
$sid = (Get-LocalUser agent-user).SID.Value
foreach ($o in @{}, @{ Boot = $true }) {
  $t = Get-Date
  $r = & "$PSScriptRoot\..\..\app\check.ps1" -AgentSid $sid @o | ConvertFrom-Json
  "took $(((Get-Date) - $t).TotalSeconds) s, services $(@($r.services.psobject.Properties).Count), items $(@($r.items).Count)"
  $r.items | ForEach-Object { "$($_.kind) | $($_.path) | $($_.text)" }
}
node "$PSScriptRoot\..\..\app\machine.mjs" Administrators
