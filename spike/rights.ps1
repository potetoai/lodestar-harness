# Spike only: gives the named accounts the right "log on as a batch job".
param([string[]]$Users)
$ErrorActionPreference = 'Stop'
$inf = Join-Path $env:TEMP 'spike-rights.inf'
& secedit.exe /export /cfg $inf /areas USER_RIGHTS | Out-Null
$line = (Get-Content -LiteralPath $inf | Where-Object { $_ -like 'SeBatchLogonRight*' }) -join ''
"before: $line"
"denied: $((Get-Content -LiteralPath $inf | Where-Object { $_ -like 'SeDenyBatchLogonRight*' }) -join '')"
$sids = foreach ($u in $Users) { '*' + (Get-LocalUser -Name $u).SID.Value; "sid: $u $((Get-LocalUser -Name $u).SID.Value)" | Out-Host }
$have = ($line -replace '^[^=]*=\s*', '') -split ',' | Where-Object { $_ }
$new = (@($have) + @($sids) | Select-Object -Unique) -join ','
Set-Content -LiteralPath $inf -Encoding Unicode -Value "[Unicode]`r`nUnicode=yes`r`n[Version]`r`nsignature=`"`$CHICAGO`$`"`r`nRevision=1`r`n[Privilege Rights]`r`nSeBatchLogonRight = $new"
& secedit.exe /configure /db (Join-Path $env:TEMP 'spike-rights.sdb') /cfg $inf /areas USER_RIGHTS | Out-Null
"secedit: $LASTEXITCODE"
