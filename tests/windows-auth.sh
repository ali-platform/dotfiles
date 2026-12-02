#!/usr/bin/env bash
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home" USERPROFILE="$tmp/windows" PATH="$tmp/bin:/usr/bin:/bin"
mkdir -p "$HOME/.local/bin" "$USERPROFILE" "$tmp/bin"
ln -s "$repo/.local/bin/gh" "$HOME/.local/bin/gh"

cat > "$tmp/bin/powershell.exe" <<'EOF'
#!/usr/bin/env bash
if [ "${MOCK_WINDOWS_GH_FAIL:-0}" = 1 ]; then exit 1; fi
printf '%s\r\n' "$MOCK_WINDOWS_GH_TOKEN"
EOF
chmod +x "$tmp/bin/powershell.exe"

export MOCK_WINDOWS_GH_TOKEN=first-token
unset GH_TOKEN GITHUB_TOKEN
test "$("$repo/.local/bin/gh" auth token)" = first-token
export MOCK_WINDOWS_GH_TOKEN=second-token
test "$("$repo/.local/bin/gh" auth token)" = second-token
test "$(GH_TOKEN=explicit-token "$repo/.local/bin/gh" auth token)" = explicit-token
if MOCK_WINDOWS_GH_FAIL=1 "$repo/.local/bin/gh" auth token >"$tmp/output" 2>"$tmp/error"; then
  echo "Expected Windows GitHub authentication to fail" >&2
  exit 1
fi
test ! -s "$tmp/output"
grep -q 'Cannot read the Windows GitHub CLI login' "$tmp/error"

git config --global --replace-all credential.https://github.com.helper ''
git config --global --add credential.https://github.com.helper '!"$HOME/.local/bin/gh" auth git-credential'
credential=$(printf 'protocol=https\nhost=github.com\n\n' | git credential fill)
[[ "$credential" == *'password=second-token'* ]]

mkdir -p "$HOME/.aws"
printf '[profile test-profile]\n' > "$HOME/.aws/config"
cat > "$tmp/bin/aws" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$MOCK_AWS_LOG"
case "$1 $2" in
  'configure export-credentials')
    if [ "${MOCK_AWS_EXPIRED:-0}" = 1 ]; then exit 1; fi
    printf '{"Expiration":"%s"}\n' "$MOCK_AWS_EXPIRATION"
    ;;
  'sso login') exit "${MOCK_AWS_LOGIN_STATUS:-0}" ;;
  'eks list-clusters') echo test-cluster ;;
  'eks update-kubeconfig') ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$tmp/bin/aws"
export MOCK_AWS_LOG="$tmp/aws.log"
export MOCK_AWS_EXPIRATION
MOCK_AWS_EXPIRATION=$(date -u -d '+10 minutes' +%Y-%m-%dT%H:%M:%SZ)
cd "$tmp"
source "$repo/.local/bin/aws-sso-login" test-profile >/dev/null
if grep -q '^sso login' "$MOCK_AWS_LOG"; then
  echo "A valid shared AWS session was unnecessarily reauthenticated" >&2
  exit 1
fi
grep -q '^eks update-kubeconfig --profile test-profile .*--name test-cluster' "$MOCK_AWS_LOG"

: > "$MOCK_AWS_LOG"
if MOCK_AWS_EXPIRED=1 MOCK_AWS_LOGIN_STATUS=1 bash -c \
  'source "$1" test-profile' _ "$repo/.local/bin/aws-sso-login" >"$tmp/output" 2>"$tmp/error"; then
  echo "Expected an AWS SSO login failure" >&2
  exit 1
fi
if grep -q '^eks ' "$MOCK_AWS_LOG"; then
  echo "AWS EKS commands ran after a failed SSO login" >&2
  exit 1
fi

mkdir -p "$HOME/.kube"
printf 'keep\n' > "$HOME/.aws/keep"
if "$repo/.local/bin/init-os.sh" >"$tmp/output" 2>"$tmp/error"; then
  echo "Expected existing local AWS directory to block setup" >&2
  exit 1
fi
grep -q 'already exists and is not linked' "$tmp/error"
test "$(cat "$HOME/.aws/keep")" = keep

rm "$HOME/.aws/keep" "$HOME/.aws/config"
rmdir "$HOME/.aws" "$HOME/.kube"
link_commands=$(awk '
  /^for shared_dir in \.aws \.kube; do$/ { count++; if (count == 2) capture = 1 }
  capture { print; if ($0 == "done") exit }
' "$repo/.local/bin/init-os.sh")
test -n "$link_commands"
source /dev/stdin <<< "$link_commands"
source /dev/stdin <<< "$link_commands"
test -L "$HOME/.aws" && test "$HOME/.aws" -ef "$USERPROFILE/.aws"
test -L "$HOME/.kube" && test "$HOME/.kube" -ef "$USERPROFILE/.kube"
cat > "$tmp/bin/sudo" <<'EOF'
#!/usr/bin/env bash
exit 42
EOF
chmod +x "$tmp/bin/sudo"
status=0
"$repo/.local/bin/init-os.sh" >"$tmp/output" 2>"$tmp/error" || status=$?
test "$status" -eq 42
test "$HOME/.aws" -ef "$USERPROFILE/.aws"
test "$HOME/.kube" -ef "$USERPROFILE/.kube"

echo "Windows authentication tests passed"
