#!/usr/bin/env bash
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home" USERPROFILE="$tmp/windows" PATH="$tmp/bin:/usr/bin:/bin"
mkdir -p "$HOME/.local/bin" "$USERPROFILE" "$tmp/bin"
git config --global credential.helper '!exit 1'
git config --global credential.https://github.com.helper '!"$HOME/.local/bin/gh" auth git-credential'
github_commands=$(awk '
  /^for github_host in github.com gist.github.com; do$/ { capture = 1 }
  capture { print; if ($0 == "done") exit }
' "$repo/.local/bin/init-os.sh")
test -n "$github_commands"
source /dev/stdin <<< "$github_commands"
source /dev/stdin <<< "$github_commands"
for host in github.com gist.github.com; do
  credential=$(printf 'protocol=https\nhost=%s\n\n' "$host" |
    GH_TOKEN=test-token git credential fill)
  [[ "$credential" == *'password=test-token'* ]]
done

populate_command=$(grep -F "git config --global --replace-all alias.populate " "$repo/.local/bin/init-os.sh")
test -n "$populate_command"
source /dev/stdin <<< "$populate_command"
source /dev/stdin <<< "$populate_command"
git init -q "$tmp/source"
mkdir -p "$tmp/source/subdir"
printf 'root\n' > "$tmp/source/root.txt"
printf 'nested\n' > "$tmp/source/subdir/nested.txt"
git -C "$tmp/source" add .
git -C "$tmp/source" -c user.name=Test -c user.email=test@example.com commit -qm initial
git clone -q --no-checkout "file://$tmp/source" "$tmp/clone"
test ! -e "$tmp/clone/root.txt"
mkdir -p "$tmp/clone/subdir"
git -C "$tmp/clone/subdir" populate
test "$(cat "$tmp/clone/root.txt")" = root
test "$(cat "$tmp/clone/subdir/nested.txt")" = nested
test -z "$(git -C "$tmp/clone" status --porcelain)"

cat > "$tmp/bin/gh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$MOCK_GH_LOG"
case "$1 $2" in
  'auth status') test -f "$MOCK_GH_AUTH_FILE" ;;
  'auth login')
    if [ "${MOCK_GH_LOGIN_STATUS:-0}" != 0 ]; then exit "$MOCK_GH_LOGIN_STATUS"; fi
    if [ "${MOCK_GH_LOGIN_NO_AUTH:-0}" != 1 ]; then touch "$MOCK_GH_AUTH_FILE"; fi
    ;;
  'repo list') echo '[]' ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$tmp/bin/gh"
export MOCK_GH_LOG="$tmp/gh.log" MOCK_GH_AUTH_FILE="$tmp/gh-authenticated"
touch "$MOCK_GH_AUTH_FILE"
"$repo/.local/bin/init-repos" >"$tmp/output" 2>"$tmp/error"
if grep -q '^auth login' "$MOCK_GH_LOG"; then
  echo "An authenticated GitHub session was unnecessarily reauthenticated" >&2
  exit 1
fi
test -f "$USERPROFILE/AppData/Roaming/Code/User/globalStorage/alefragnani.project-manager/projects.json"

rm "$MOCK_GH_AUTH_FILE"
: > "$MOCK_GH_LOG"
"$repo/.local/bin/init-repos" >"$tmp/output" 2>"$tmp/error"
grep -Fx 'auth login --hostname github.com --git-protocol https --scopes admin:enterprise,admin:org,admin:org_hook,admin:repo_hook,repo,workflow,write:packages,user:email' "$MOCK_GH_LOG" >/dev/null
test "$(grep -c '^auth status' "$MOCK_GH_LOG")" -eq 2
grep -q '^repo list' "$MOCK_GH_LOG"

rm "$MOCK_GH_AUTH_FILE"
: > "$MOCK_GH_LOG"
if MOCK_GH_LOGIN_STATUS=1 "$repo/.local/bin/init-repos" >"$tmp/output" 2>"$tmp/error"; then
  echo "Expected failed GitHub login to block repository setup" >&2
  exit 1
fi
grep -q 'GitHub login failed' "$tmp/error"
if grep -q '^repo list' "$MOCK_GH_LOG"; then
  echo "Repositories were listed after a failed GitHub login" >&2
  exit 1
fi

: > "$MOCK_GH_LOG"
if MOCK_GH_LOGIN_NO_AUTH=1 "$repo/.local/bin/init-repos" >"$tmp/output" 2>"$tmp/error"; then
  echo "Expected an unsuccessful GitHub login to block repository setup" >&2
  exit 1
fi
grep -q 'GitHub authentication is still unavailable' "$tmp/error"
if grep -q '^repo list' "$MOCK_GH_LOG"; then
  echo "Repositories were listed without GitHub authentication" >&2
  exit 1
fi
rm "$tmp/bin/gh"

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
touch "$HOME/.local/bin/gh"
if "$repo/.local/bin/init-os.sh" >"$tmp/output" 2>"$tmp/error"; then
  echo "Expected a local gh wrapper to block setup" >&2
  exit 1
fi
grep -q 'shadows the Ubuntu GitHub CLI' "$tmp/error"
test -f "$HOME/.local/bin/gh"
rm "$HOME/.local/bin/gh"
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
