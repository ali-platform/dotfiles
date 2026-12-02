$ErrorActionPreference = 'Stop'
Import-Module PSReadLine
. "$env:REPO/.config/powershell/completions.ps1"

function Assert-Completion($line, $expected) {
  $matches = [System.Management.Automation.CommandCompletion]::CompleteInput(
    $line, $line.Length, $null
  ).CompletionMatches.CompletionText
  if (-not ($matches | Where-Object { $_.Trim() -eq $expected })) {
    throw "Expected '$expected' for '$line'; got: $($matches -join ', ')"
  }
}

$env:COMP_LINE = 'previous line'
$env:COMP_POINT = '42'
$env:COMP_WORDS = 'previous words'
$env:COMP_CWORD = '7'
$env:PIP_AUTO_COMPLETE = 'previous value'
Assert-Completion 'kubectl ver' 'version'
Assert-Completion 'k ver' 'version'
Assert-Completion 'aws s3' 's3'
Assert-Completion 'pip3 ins' 'install'
if ($env:COMP_LINE -ne 'previous line' -or $env:COMP_POINT -ne '42' -or
    $env:COMP_WORDS -ne 'previous words' -or $env:COMP_CWORD -ne '7' -or
    $env:PIP_AUTO_COMPLETE -ne 'previous value') {
  throw 'Completion did not restore the environment'
}
Write-Output 'PowerShell completion tests passed'
