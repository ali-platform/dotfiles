#!/usr/bin/env bash
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export PATH="$tmp/bin:/usr/bin:/bin" MOCK_APT_LOG="$tmp/apt.log"
mkdir -p "$tmp/bin"

cat > "$tmp/bin/apt-cache" <<'EOF'
#!/usr/bin/env bash
test "$*" = "depends libicu-dev"
printf 'libicu-dev\n  Depends: %s\n' "$MOCK_ICU_PACKAGE"
EOF
cat > "$tmp/bin/sudo" <<'EOF'
#!/usr/bin/env bash
exec env "$@"
EOF
cat > "$tmp/bin/apt-get" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$MOCK_APT_LOG"
exit "${MOCK_APT_STATUS:-0}"
EOF
chmod +x "$tmp/bin/apt-cache" "$tmp/bin/sudo" "$tmp/bin/apt-get"

icu_commands=$(awk '
  /^icu_dependencies=/ { capture = 1 }
  /^available_version="7.7.0"/ { exit }
  capture { print }
' "$repo/.local/bin/update-os")
test -n "$icu_commands"
for package in libicu74 libicu78; do
  MOCK_ICU_PACKAGE="$package" bash -e -c "$icu_commands"
  grep -qx -- "-yq install $package" "$MOCK_APT_LOG"
done
if MOCK_ICU_PACKAGE=unknown bash -e -c "$icu_commands" >"$tmp/output" 2>"$tmp/error"; then
  echo "Expected an unknown ICU package to fail" >&2
  exit 1
fi
grep -q 'Unable to determine the Ubuntu ICU runtime package' "$tmp/error"
if MOCK_ICU_PACKAGE=libicu78 MOCK_APT_STATUS=1 bash -e -c "$icu_commands"; then
  echo "Expected an ICU installation failure" >&2
  exit 1
fi

cat > "$tmp/bin/pwsh" <<'EOF'
#!/usr/bin/env bash
printf 'invoked\n' >> "$MOCK_PWSH_LOG"
cat >/dev/null
case "$*" in
  *'$missing = @('*)
    if [ "${MOCK_PWSH_FAILURE:-0}" = 1 ]; then exit 1; fi
    printf '%s' "${MOCK_MISSING_MODULES:-}"
    ;;
  *)
    case "$*" in
      *'-Repository PSGallery'*) ;;
      *) echo "PowerShell modules must be installed from PSGallery" >&2; exit 1 ;;
    esac
    exit "${MOCK_INSTALL_STATUS:-0}"
    ;;
esac
EOF
chmod +x "$tmp/bin/pwsh"
export MOCK_PWSH_LOG="$tmp/pwsh.log"
module_commands=$(awk '
  /^missing_modules=\$\(pwsh / { capture = 1 }
  capture && /^echo / { exit }
  capture { print }
' "$repo/.local/bin/update-os")
test -n "$module_commands"
MOCK_MISSING_MODULES=Microsoft.Graph powershell_updated=false bash -e -c "$module_commands" >"$tmp/output"
test "$(wc -l < "$MOCK_PWSH_LOG")" -eq 2
: > "$MOCK_PWSH_LOG"
powershell_updated=false bash -e -c "$module_commands" >"$tmp/output"
test "$(wc -l < "$MOCK_PWSH_LOG")" -eq 1
: > "$MOCK_PWSH_LOG"
powershell_updated=true bash -e -c "$module_commands" >"$tmp/output"
test "$(wc -l < "$MOCK_PWSH_LOG")" -eq 2
: > "$MOCK_PWSH_LOG"
if MOCK_PWSH_FAILURE=1 powershell_updated=false bash -e -c "$module_commands" >"$tmp/output"; then
  echo "Expected module detection failure to stop setup" >&2
  exit 1
fi
test "$(wc -l < "$MOCK_PWSH_LOG")" -eq 1

: > "$MOCK_PWSH_LOG"
if MOCK_MISSING_MODULES=Microsoft.Graph MOCK_INSTALL_STATUS=1 powershell_updated=false \
  bash -e -c "$module_commands" >"$tmp/output"; then
  echo "Expected module installation failure to stop setup" >&2
  exit 1
fi
test "$(wc -l < "$MOCK_PWSH_LOG")" -eq 2

mkdir -p "$tmp/home/.local/bin"
cat > "$tmp/home/.local/bin/init-repos" <<'EOF'
#!/usr/bin/env bash
printf 'init-repos\n' >> "$MOCK_INIT_LOG"
exit "${MOCK_INIT_STATUS:-0}"
EOF
chmod +x "$tmp/home/.local/bin/init-repos"
export MOCK_INIT_LOG="$tmp/init.log"
init_commands=$(awk '
  /^echo -e .*Initializing repositories/ { capture = 1 }
  capture { print }
' "$repo/.local/bin/update-os")
test -n "$init_commands"
HOME="$tmp/home" bash -e -c "$init_commands" >"$tmp/output"
grep -qx 'init-repos' "$MOCK_INIT_LOG"
grep -q 'Tools Update Complete' "$tmp/output"
if HOME="$tmp/home" MOCK_INIT_STATUS=1 bash -e -c "$init_commands" >"$tmp/output"; then
  echo "Expected repository initialization failure to stop the updater" >&2
  exit 1
fi
if grep -q 'Tools Update Complete' "$tmp/output"; then
  echo "Updater reported success after repository initialization failed" >&2
  exit 1
fi

echo "Updater tests passed"
