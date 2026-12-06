#!/usr/bin/env bash

#!/bin/bash
set -e

if [ -r /etc/os-release ]; then
  . /etc/os-release
fi

UBUNTU_CODENAME="${UBUNTU_CODENAME:-${VERSION_CODENAME:-$(lsb_release -cs 2>/dev/null || true)}}"

# Repositories that do not publish for Resolute Raccoon can use Noble's packages.
# This also keeps the script working for future Ubuntu releases.
case "$UBUNTU_CODENAME" in
  noble|jammy|focal)
    COMPATIBLE_APT_CODENAME="$UBUNTU_CODENAME"
    ;;
  *)
    COMPATIBLE_APT_CODENAME=noble
    ;;
esac

if [ -z "${USERPROFILE:-}" ] || [ ! -d "$USERPROFILE" ]; then
  echo "USERPROFILE must point to the Windows profile directory accessible from WSL." >&2
  exit 1
fi

for shared_dir in .aws .kube; do
  local_dir="$HOME/$shared_dir"
  windows_dir="$USERPROFILE/$shared_dir"
  if { [ -e "$local_dir" ] || [ -L "$local_dir" ]; } &&
     ! { [ -L "$local_dir" ] && [ "$local_dir" -ef "$windows_dir" ]; }; then
    echo "$local_dir already exists and is not linked to $windows_dir. Move it aside before running setup." >&2
    exit 1
  fi
done

if [ -e "$HOME/.local/bin/gh" ] || [ -L "$HOME/.local/bin/gh" ]; then
  echo "$HOME/.local/bin/gh shadows the Ubuntu GitHub CLI. Move or remove it before running setup." >&2
  exit 1
fi

# Set correct permissions for mount Windows drive
sudo tee /etc/wsl.conf > /dev/null <<'EOF'
[boot]
systemd=true
[automount]
enabled = true
options = "metadata,umask=0077,fmask=0077"
EOF

# Enable gradual memory reclaim in the global WSL config on the Windows host
# https://learn.microsoft.com/en-us/windows/wsl/wsl-config#experimental-settings
WSLCONFIG="$USERPROFILE/.wslconfig"
if [ -d "$USERPROFILE" ]
then
  [ -f "$WSLCONFIG" ] || touch "$WSLCONFIG"
  WSLCONFIG_NEW="$(mktemp)"
  # Keep unrelated lines and preserve CRLF when the file uses it.
  awk '
    { line = $0; cr = sub(/\r$/, "", line) ? "\r" : ""; if (cr != "") eol = "\r"; key = tolower(line) }
    key ~ /^[ \t]*\[/ { in_exp = (key ~ /^[ \t]*\[experimental\][ \t]*$/) }
    in_exp && key ~ /^[ \t]*automemoryreclaim[ \t]*=/ { next }
    { print; last = line }
    in_exp && !done && key ~ /^[ \t]*\[/ { print "autoMemoryReclaim=gradual" cr; done = 1 }
    END {
      if (done) exit
      if (NR && last !~ /^[ \t]*$/) print eol
      print "[experimental]" eol
      print "autoMemoryReclaim=gradual" eol
    }
  ' "$WSLCONFIG" > "$WSLCONFIG_NEW"
  if ! cmp -s "$WSLCONFIG_NEW" "$WSLCONFIG"
  then
    cat "$WSLCONFIG_NEW" > "$WSLCONFIG"
    echo "Updated $WSLCONFIG. Run 'wsl --shutdown' from Windows to apply it."
  fi
  rm -f "$WSLCONFIG_NEW"
else
  echo "USERPROFILE is not a directory. Skipping the .wslconfig update."
fi


echo ''
echo -e "\e[1;36m------\e[0m"
echo -e "\e[1;36mConfigure WSL memory reclaim\e[0m"
# When the VM is idle, WSL gives cached Linux memory back to Windows in small steps.
# .wslconfig belongs to the Windows user and can hold other settings, so change only
# [experimental] autoMemoryReclaim and keep the rest of the file.
# https://learn.microsoft.com/en-us/windows/wsl/wsl-config#experimental-settings
if [ -d "$USERPROFILE" ]; then
  wslconfig="$USERPROFILE/.wslconfig"
  wslconfig_tmp=$(mktemp)
  touch "$wslconfig"
  awk 'BEGIN { ORS = "\r\n" }
    { sub(/\r$/, "") }
    /^[[:space:]]*\[/ { in_experimental = (tolower($0) ~ /^[[:space:]]*\[experimental\][[:space:]]*$/) }
    in_experimental && tolower($0) ~ /^[[:space:]]*automemoryreclaim[[:space:]]*=/ { next }
    { print }
    in_experimental && !done && /^[[:space:]]*\[/ { print "autoMemoryReclaim=gradual"; done = 1 }
    END { if (!done) { if (NR) print ""; print "[experimental]"; print "autoMemoryReclaim=gradual" } }' \
    "$wslconfig" > "$wslconfig_tmp"
  if ! cmp -s "$wslconfig_tmp" "$wslconfig"; then
    cat "$wslconfig_tmp" > "$wslconfig"
    echo "Updated $wslconfig. Run 'wsl --shutdown' from Windows to apply it."
  fi
  rm -f "$wslconfig_tmp"
else
  echo "Did not change .wslconfig because USERPROFILE is not set to a directory."
fi


echo ''
echo -e "\e[1;36m------\e[0m"
echo -e "\e[1;36mUpdate apt\e[0m"
sudo DEBIAN_FRONTEND=noninteractive apt-get -yq update


echo ''
echo -e "\e[1;36m------\e[0m"
echo -e "\e[1;36mInstall core packages\e[0m"
sudo DEBIAN_FRONTEND=noninteractive apt-get --assume-yes install \
  apt-transport-https \
  ca-certificates \
  lsb-release \
  systemd-timesyncd \
  gnupg2 \
  curl \
  wget \
  software-properties-common \
  build-essential \
  make \
  procps \
  file \
  gcc \
  git \
  gettext \
  unzip \
  jq \
  bash \
  bash-completion \
  ripgrep \
  nano \
  xclip \
  openssl \
  gnupg-agent \
  inetutils-traceroute \
  bind9-dnsutils \
  tcpdump \
  keychain \
  openssh-client \
  xdg-utils \
  socat

# Fix landscape-sysinfo.cache error in WSL
# https://askubuntu.com/questions/1414483/landscape-sysinfo-cache-permission-denied-when-i-start-ubuntu-22-04-in-wsl
sudo DEBIAN_FRONTEND=noninteractive apt-get --assume-yes remove landscape-common
rm -f ~/.motd_shown

echo ''
echo -e "\e[1;36m------\e[0m"
echo -e "\e[1;36mAdding PPA for WSLU \e[0m"
# wslu has no 26.04 (resolute) release yet; add the PPA, then pin it to the latest supported LTS
sudo add-apt-repository -y --no-update ppa:wslutilities/wslu
for wslu_source in /etc/apt/sources.list.d/wslutilities-ubuntu-wslu-*.sources; do
  if [ ! -f "$wslu_source" ]; then
    echo "WSLU PPA source file not found; cannot configure the repository." >&2
    exit 1
  fi
  sudo sed -i "s/^Suites: .*$/Suites: ${COMPATIBLE_APT_CODENAME}/" "$wslu_source"
done

echo ''
echo -e "\e[1;36m------\e[0m"
echo -e "\e[1;36mAdding PPA for Git \e[0m"
sudo add-apt-repository ppa:git-core/ppa --yes

echo ''
echo -e "\e[1;36m------\e[0m"
echo -e "\e[1;36mAdding PPA for NodeJs \e[0m"
curl -fsSL https://deb.nodesource.com/setup_current.x | sudo bash -s

echo ''
echo -e "\e[1;36m------\e[0m"
echo -e "\e[1;36mAdding GitHub package source \e[0m"
sudo mkdir -p /etc/apt/keyrings
(set -o pipefail; curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg | sudo tee /etc/apt/keyrings/githubcli-archive-keyring.gpg > /dev/null)
sudo chmod go+r /etc/apt/keyrings/githubcli-archive-keyring.gpg
echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" | sudo tee /etc/apt/sources.list.d/github-cli.list > /dev/null


echo ''
echo -e "\e[1;36m------\e[0m"
echo -e "\e[1;36mInstall Microsoft signing key \e[0m"
sudo mkdir -p /etc/apt/keyrings
curl -sLS https://packages.microsoft.com/keys/microsoft.asc |
  gpg --dearmor | sudo tee /etc/apt/keyrings/microsoft.gpg > /dev/null
sudo chmod go+r /etc/apt/keyrings/microsoft.gpg

echo ''
echo -e "\e[1;36m------\e[0m"
echo -e "\e[1;36mInstall Azure CLI software repository \e[0m"
# Azure CLI has no 26.04 (resolute) repo yet; pin to the latest supported LTS
AZ_DIST="$COMPATIBLE_APT_CODENAME"
echo "Types: deb
URIs: https://packages.microsoft.com/repos/azure-cli/
Suites: ${AZ_DIST}
Components: main
Architectures: $(dpkg --print-architecture)
Signed-by: /etc/apt/keyrings/microsoft.gpg" | sudo tee /etc/apt/sources.list.d/azure-cli.sources


# sudo tee /usr/lib/binfmt.d/WSLInterop.conf > /dev/null <<'EOF'
# :WSLInterop:M::MZ::/init:PF
# EOF


echo ''
echo -e "\e[1;36m------\e[0m"
echo -e "\e[1;36mInstall k6 GPG keys\e[0m"
sudo rm -rf /usr/share/keyrings/k6-archive-keyring.gpg
curl -fsSL https://dl.k6.io/key.gpg | sudo gpg --dearmor -o /usr/share/keyrings/k6-archive-keyring.gpg
echo "deb [signed-by=/usr/share/keyrings/k6-archive-keyring.gpg] https://dl.k6.io/deb stable main" | sudo tee /etc/apt/sources.list.d/k6.list


echo ''
echo -e "\e[1;36m------\e[0m"
echo -e "\e[1;36mInstall python deadsnakes PPA\e[0m"
if [ "$UBUNTU_CODENAME" != "resolute" ]; then
  sudo add-apt-repository -y ppa:deadsnakes/ppa
fi


echo ''
echo -e "\e[1;36m------\e[0m"
echo -e "\e[1;36mInstall Hashicorp GPG keys\e[0m"
sudo rm -rf /usr/share/keyrings/hashicorp-archive-keyring.gpg
curl -fsSL https://apt.releases.hashicorp.com/gpg | sudo gpg --dearmor -o /usr/share/keyrings/hashicorp-archive-keyring.gpg
echo "deb [arch=amd64 signed-by=/usr/share/keyrings/hashicorp-archive-keyring.gpg] https://apt.releases.hashicorp.com ${COMPATIBLE_APT_CODENAME} main" | sudo tee /etc/apt/sources.list.d/hashicorp.list


echo ''
echo -e "\e[1;36m------\e[0m"
echo -e "\e[1;36mInstall PostgreSQL GPG keys\e[0m"
sudo rm -rf /usr/share/keyrings/postgresql-archive-keyring.gpg
curl -fsSL https://www.postgresql.org/media/keys/ACCC4CF8.asc | sudo gpg --dearmor -o /usr/share/keyrings/postgresql-archive-keyring.gpg
PGDG_CODENAME="$COMPATIBLE_APT_CODENAME"
if [ "$UBUNTU_CODENAME" = "resolute" ]; then
  PGDG_CODENAME="$UBUNTU_CODENAME"
fi
echo "deb [signed-by=/usr/share/keyrings/postgresql-archive-keyring.gpg] https://apt.postgresql.org/pub/repos/apt ${PGDG_CODENAME}-pgdg main" | sudo tee /etc/apt/sources.list.d/pgdg.list


echo ''
echo -e "\e[1;36m------\e[0m"
echo -e "\e[1;36mUpdate apt based on new repos\e[0m"
sudo DEBIAN_FRONTEND=noninteractive apt-get -yq update

echo ''
echo -e "\e[1;36m------\e[0m"
echo -e "\e[1;36mInstalling common tools via apt\e[0m"
sudo DEBIAN_FRONTEND=noninteractive apt-get -yq install \
  python3.14 \
  python3.14-venv \
  python3-pip \
  python3-crcmod \
  virtualenv \
  wslu \
  gh \
  nodejs \
  azure-cli \
  postgresql-client \
  mysql-client

for clipboard_tool in /usr/bin/wslclip /usr/bin/xclip; do
  if [ ! -x "$clipboard_tool" ]; then
    echo "Clipboard utility is missing: $clipboard_tool" >&2
    exit 1
  fi
done

echo ''
echo -e "\e[1;36m------\e[0m"
echo -e "\e[1;36mUpgrade packages from apt\e[0m"
sudo DEBIAN_FRONTEND=noninteractive apt-get --yes -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold" upgrade
echo ''


echo ''
echo -e "\e[1;36m------\e[0m"
echo -e "\e[1;36mClean up packages from apt\e[0m"
sudo DEBIAN_FRONTEND=noninteractive apt-get --yes -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold" auto-remove
sudo systemctl daemon-reload
echo ''

# Remove any previous snap installs of tools we now install via apt/binaries
if command -v snap >/dev/null 2>&1; then
  for snap_pkg in yq yt-dlp aws-cli helm kubectl; do
    if snap list "$snap_pkg" >/dev/null 2>&1; then
      echo "Removing snap package: $snap_pkg"
      sudo snap remove "$snap_pkg" || true
    fi
  done
fi

echo ''
echo -e "\e[1;36m------\e[0m"
echo -e "\e[1;36mInstall Helm apt repository\e[0m"
curl -fsSL https://packages.buildkite.com/helm-linux/helm-debian/gpgkey | gpg --dearmor | sudo tee /usr/share/keyrings/helm.gpg > /dev/null
echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/helm.gpg] https://packages.buildkite.com/helm-linux/helm-debian/any/ any main" | sudo tee /etc/apt/sources.list.d/helm-stable-debian.list > /dev/null

echo ''
echo -e "\e[1;36m------\e[0m"
echo -e "\e[1;36mInstall kubectl apt repository\e[0m"
# pkgs.k8s.io uses versioned channels; pin to the current stable minor
KUBE_STABLE=$(curl -fsSL https://dl.k8s.io/release/stable.txt)
KUBE_MINOR=$(echo "$KUBE_STABLE" | sed -E 's/^v([0-9]+\.[0-9]+).*/\1/')
curl -fsSL "https://pkgs.k8s.io/core:/stable:/v${KUBE_MINOR}/deb/Release.key" | sudo gpg --batch --yes --dearmor -o /etc/apt/keyrings/kubernetes-apt-keyring.gpg
sudo chmod 644 /etc/apt/keyrings/kubernetes-apt-keyring.gpg
echo "deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] https://pkgs.k8s.io/core:/stable:/v${KUBE_MINOR}/deb/ /" | sudo tee /etc/apt/sources.list.d/kubernetes.list > /dev/null

echo ''
echo -e "\e[1;36m------\e[0m"
echo -e "\e[1;36mInstall helm and kubectl via apt\e[0m"
sudo DEBIAN_FRONTEND=noninteractive apt-get -yq update
sudo DEBIAN_FRONTEND=noninteractive apt-get -yq install helm kubectl

echo ''
echo -e "\e[1;36m------\e[0m"
echo -e "\e[1;36mInitialize corepack\e[0m"
sudo npm install -g corepack
corepack enable yarn
corepack enable pnpm

(
  export COREPACK_ENABLE_DOWNLOAD_PROMPT=0
  pnpm config set "//npm.pkg.github.com/:_authToken" '${NODE_AUTH_TOKEN}'
  pnpm config set "@acceleratelearning:registry" "https://npm.pkg.github.com"
  pnpm config set "registry" "https://registry.npmjs.org/"
)



echo ''
echo -e "\e[1;36m------\e[0m"
echo -e "\e[1;36mCreate symlinks to Windows host\e[0m"
for shared_dir in .aws .kube; do
  mkdir -p "$USERPROFILE/$shared_dir"
  if [ ! -L "$HOME/$shared_dir" ]; then
    ln -sT "$USERPROFILE/$shared_dir" "$HOME/$shared_dir"
  fi
  if [ ! "$HOME/$shared_dir" -ef "$USERPROFILE/$shared_dir" ]; then
    echo "$HOME/$shared_dir does not link to $USERPROFILE/$shared_dir." >&2
    exit 1
  fi
done
for github_host in github.com gist.github.com; do
  git config --global --replace-all "credential.https://$github_host.helper" ""
  git config --global --add "credential.https://$github_host.helper" '!/usr/bin/gh auth git-credential'
done
git config --global --replace-all alias.populate 'restore --source=HEAD --staged --worktree :/'
mkdir -p ~/.ssh
chmod 700 ~/.ssh
ln -sf "$USERPROFILE/.ssh/config" "$HOME/.ssh/config"
ln -sf "$USERPROFILE/.ssh/id_ed25519" "$HOME/.ssh/id_ed25519"
ln -sf "$USERPROFILE/.ssh/id_ed25519.pub" "$HOME/.ssh/id_ed25519.pub"
ssh-keyscan github.com >> ~/.ssh/known_hosts
chmod 600 ~/.ssh/known_hosts

# Make sure user can run docker without sudo
# Create docker group if it doesn't exist with gid 1001 (same as Windows Docker Desktop)
if ! getent group docker > /dev/null; then
  sudo groupadd -g 1001 docker
fi
sudo usermod -aG docker $USER


sudo curl -s https://raw.githubusercontent.com/docker/docker-ce/master/components/cli/contrib/completion/bash/docker -o /etc/bash_completion.d/docker.sh

# Set up AWS CLI completion in bash_completion.d directory for all users
if [ ! -f /etc/bash_completion.d/aws.sh ]; then
  echo 'Installing AWS CLI completion for all users...'
  echo 'complete -C /usr/local/bin/aws_completer aws' | sudo tee /etc/bash_completion.d/aws.sh > /dev/null
fi

. ~/.local/bin/update-os

pwsh -NoProfile -Command - <<'EOF'
Connect-Graph -NoWelcome -Scopes User.Read.All
$context = Get-MgContext
$user = Get-MgUser -UserId $context.Account
git config --global user.email "$($user.Mail)"
git config --global user.name "$($user.DisplayName)"
EOF

echo ''
echo -e "\e[1;32m------\e[0m"
echo -e "\e[1;32mOS Initialization Complete\e[0m"
echo "Run 'source ~/.bash_profile' to refresh package-manager credentials."
