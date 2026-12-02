$completionCache = if ($env:XDG_CACHE_HOME) { $env:XDG_CACHE_HOME } else { Join-Path $HOME '.cache' }
$completionDir = Join-Path $completionCache 'dotfiles/completions/powershell'
foreach ($tool in @('kubectl', 'helm', 'argocd', 'kustomize', 'yq', 'k6', 'gh', 'pnpm', 'uv', 'uvx')) {
  $completionFile = Join-Path $completionDir "$tool.ps1"
  if ((Get-Command $tool -ErrorAction SilentlyContinue) -and (Test-Path -LiteralPath $completionFile)) {
    . $completionFile
  }
}
if ((Get-Command kubectl -ErrorAction SilentlyContinue) -and $null -ne ${__kubectlCompleterBlock}) {
  Register-ArgumentCompleter -Native -CommandName k -ScriptBlock ${__kubectlCompleterBlock}
}

if (Get-Command aws_completer -ErrorAction SilentlyContinue) {
  Register-ArgumentCompleter -Native -CommandName aws -ScriptBlock {
    param($wordToComplete, $commandAst, $cursorPosition)
    $previousLine = [Environment]::GetEnvironmentVariable('COMP_LINE')
    $previousPoint = [Environment]::GetEnvironmentVariable('COMP_POINT')
    try {
      $line = $commandAst.Extent.Text
      $offset = $cursorPosition - $commandAst.Extent.StartOffset
      if ($offset -gt $line.Length) { $line += ' ' * ($offset - $line.Length) }
      $env:COMP_LINE = $line
      $env:COMP_POINT = $offset
      & aws_completer | ForEach-Object {
        [System.Management.Automation.CompletionResult]::new($_, $_, 'ParameterValue', $_)
      }
    } finally {
      [Environment]::SetEnvironmentVariable('COMP_LINE', $previousLine)
      [Environment]::SetEnvironmentVariable('COMP_POINT', $previousPoint)
    }
  }
}

foreach ($pipCommand in @('pip', 'pip3')) {
  if (Get-Command $pipCommand -ErrorAction SilentlyContinue) {
    Register-ArgumentCompleter -Native -CommandName $pipCommand -ScriptBlock {
      param($wordToComplete, $commandAst, $cursorPosition)
      $previousWords = [Environment]::GetEnvironmentVariable('COMP_WORDS')
      $previousIndex = [Environment]::GetEnvironmentVariable('COMP_CWORD')
      $previousAutocomplete = [Environment]::GetEnvironmentVariable('PIP_AUTO_COMPLETE')
      try {
        $line = $commandAst.Extent.Text
        $offset = $cursorPosition - $commandAst.Extent.StartOffset
        if ($offset -gt $line.Length) { $line += ' ' * ($offset - $line.Length) }
        $line = $line.Substring(0, $offset)
        $env:COMP_WORDS = $line
        $env:COMP_CWORD = ($line -split '\s+').Count - 1
        $env:PIP_AUTO_COMPLETE = '1'
        & $commandAst.CommandElements[0].Value | ForEach-Object {
          $_ -split '\s+' | Where-Object { $_ } | ForEach-Object {
            [System.Management.Automation.CompletionResult]::new($_, $_, 'ParameterValue', $_)
          }
        }
      } finally {
        [Environment]::SetEnvironmentVariable('COMP_WORDS', $previousWords)
        [Environment]::SetEnvironmentVariable('COMP_CWORD', $previousIndex)
        [Environment]::SetEnvironmentVariable('PIP_AUTO_COMPLETE', $previousAutocomplete)
      }
    }
  }
}
Remove-Variable completionCache, completionDir, completionFile, tool, pipCommand -ErrorAction SilentlyContinue
