#!/usr/bin/env bash
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export PATH="$tmp/bin:/usr/bin:/bin" MOCK_PNPM_LOG="$tmp/pnpm.log"
mkdir -p "$tmp/bin"

cat > "$tmp/bin/pnpm" <<'EOF'
#!/usr/bin/env bash
printf '%s %s\n' "${COREPACK_ENABLE_DOWNLOAD_PROMPT:-unset}" "$*" >> "$MOCK_PNPM_LOG"
EOF
chmod +x "$tmp/bin/pnpm"

pnpm_commands=$(awk '
  /^corepack enable pnpm$/ { found = 1; next }
  found && /^\($/ { capture = 1 }
  capture { print; if ($0 == ")") exit }
' "$repo/.local/bin/init-os.sh")
test -n "$pnpm_commands"
export COREPACK_ENABLE_DOWNLOAD_PROMPT=1
source /dev/stdin <<< "$pnpm_commands"
test "$COREPACK_ENABLE_DOWNLOAD_PROMPT" = 1
grep -Fx '0 config set //npm.pkg.github.com/:_authToken ${NODE_AUTH_TOKEN}' "$MOCK_PNPM_LOG" >/dev/null
grep -Fx '0 config set @acceleratelearning:registry https://npm.pkg.github.com' "$MOCK_PNPM_LOG" >/dev/null
grep -Fx '0 config set registry https://registry.npmjs.org/' "$MOCK_PNPM_LOG" >/dev/null
test "$(wc -l < "$MOCK_PNPM_LOG")" -eq 3

export GNUPGHOME="$tmp/gnupg" MOCK_KEY="$tmp/key.asc" KUBE_MINOR=1.30
mkdir -m 700 "$GNUPGHOME"
gpg --batch --quiet --passphrase '' --quick-generate-key 'Setup test <test@example.com>' ed25519 sign 0
gpg --batch --armor --export 'test@example.com' > "$MOCK_KEY"
cat > "$tmp/bin/curl" <<'EOF'
#!/usr/bin/env bash
cat "$MOCK_KEY"
EOF
cat > "$tmp/bin/sudo" <<'EOF'
#!/usr/bin/env bash
exec "$@"
EOF
chmod +x "$tmp/bin/curl" "$tmp/bin/sudo"
key_command=$(grep -F 'deb/Release.key" | sudo gpg ' "$repo/.local/bin/init-os.sh")
test -n "$key_command"
key_command=${key_command//\/etc\/apt\/keyrings\/kubernetes-apt-keyring.gpg/$tmp\/kubernetes-apt-keyring.gpg}
printf 'old key\n' > "$tmp/kubernetes-apt-keyring.gpg"
source /dev/stdin <<< "$key_command"
gpg --batch --show-keys "$tmp/kubernetes-apt-keyring.gpg" >/dev/null 2>&1
cp "$tmp/kubernetes-apt-keyring.gpg" "$tmp/expected.gpg"
source /dev/stdin <<< "$key_command"
cmp "$tmp/expected.gpg" "$tmp/kubernetes-apt-keyring.gpg"

echo "Initialization tests passed"
