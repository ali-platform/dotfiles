#!/usr/bin/env bash
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
kubectl_path=$(command -v kubectl)
aws_completer_path=$(command -v aws_completer)
command -v pip3 >/dev/null
command -v pwsh >/dev/null
export REPO="$repo" HOME="$tmp/home" XDG_CACHE_HOME="$tmp/cache"
export AWS_CONFIG_FILE="$tmp/aws-config" AWS_SHARED_CREDENTIALS_FILE="$tmp/aws-credentials"
mkdir -p "$HOME/.local/bin"
ln -s "$kubectl_path" "$HOME/.local/bin/kubectl"
ln -s "$aws_completer_path" "$HOME/.local/bin/aws_completer"
ln -s "$repo/.local/bin/k" "$HOME/.local/bin/k"
cat > "$HOME/.local/bin/ssh-add" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
cat > "$HOME/.local/bin/pnpm" <<'EOF'
#!/usr/bin/env bash
echo '# test completion'
EOF
chmod +x "$HOME/.local/bin/ssh-add" "$HOME/.local/bin/pnpm"
export PATH="$HOME/.local/bin:/usr/bin:/bin"

"$repo/.local/bin/setup-completions" > "$tmp/setup.log"
cache="$XDG_CACHE_HOME/dotfiles/completions"
before=$(sha256sum "$cache/bash/kubectl" "$cache/powershell/kubectl.ps1")
if ! PATH="$HOME/.local/bin:/usr/local/bin:/usr/bin:/bin" command -v argocd >/dev/null 2>&1; then
  printf 'exit 96\n' > "$cache/bash/argocd"
  printf 'throw "Stale completion loaded"\n' > "$cache/powershell/argocd.ps1"
  expect_missing_argocd=1
fi
"$repo/.local/bin/setup-completions" > "$tmp/setup.log"
test "$before" = "$(sha256sum "$cache/bash/kubectl" "$cache/powershell/kubectl.ps1")"
if [ "${expect_missing_argocd:-0}" = 1 ]; then
  grep -q 'Skipping bash completion for argocd' "$tmp/setup.log"
  grep -q 'Skipping powershell completion for argocd' "$tmp/setup.log"
fi

if ! bash --rcfile "$repo/.bashrc" -i -c '
  set -e
  complete -p k | grep -q __start_kubectl
  complete -p aws | grep -q aws_completer
  for command in kubectl k; do
    COMP_WORDS=("$command" ver)
    COMP_CWORD=1
    COMP_LINE="$command ver"
    COMP_POINT=${#COMP_LINE}
    COMPREPLY=()
    __start_kubectl "$command" ver "$command" || :
    [[ " ${COMPREPLY[*]} " == *" version "* ]] || exit 1
  done
' 2> "$tmp/bash.err"; then
  cat "$tmp/bash.err" >&2
  exit 1
fi
pwsh -NoLogo -NoProfile -File "$repo/tests/completions.ps1"

rm "$HOME/.local/bin/kubectl"
cat > "$HOME/.local/bin/kubectl" <<'EOF'
#!/usr/bin/env bash
if [ "$2" = bash ]; then
  echo '# valid Bash completion'
else
  echo 'invalid {'
fi
EOF
chmod +x "$HOME/.local/bin/kubectl"
ps_before=$(sha256sum "$cache/powershell/kubectl.ps1")
if "$repo/.local/bin/setup-completions" > "$tmp/setup.log" 2> "$tmp/setup.err"; then
  echo 'Expected invalid PowerShell completion to fail' >&2
  exit 1
fi
grep -q 'Invalid PowerShell completion for kubectl' "$tmp/setup.err"
test "$ps_before" = "$(sha256sum "$cache/powershell/kubectl.ps1")"
printf '#!/usr/bin/env bash\nexit 1\n' > "$HOME/.local/bin/kubectl"
bash_before=$(sha256sum "$cache/bash/kubectl")
if "$repo/.local/bin/setup-completions" > "$tmp/setup.log" 2> "$tmp/setup.err"; then
  echo 'Expected a failed generator to fail setup' >&2
  exit 1
fi
grep -q 'Failed to generate bash completion for kubectl' "$tmp/setup.err"
test "$bash_before" = "$(sha256sum "$cache/bash/kubectl")"
echo 'Bash completion tests passed'
