#!/bin/bash
# Install Denial and Droidloom on Fedora from their signed repos.
set -euo pipefail

KEY_URL="https://packages.denialwm.org/denial-repo-key.asc"
KEY_FPR="AE4108FA5E91E26BE0EE331E0F5B3AD16E023091"

key=$(mktemp)
trap 'rm -f "$key"' EXIT

echo "fetching signing key..."
curl -fsSL --retry 3 "$KEY_URL" -o "$key"
fpr=$(gpg --batch --show-keys --with-colons --fingerprint "$key" | awk -F: '$1 == "fpr" { print toupper($10); exit }')
if [ "$fpr" != "$KEY_FPR" ]; then
  echo "unexpected signing key: ${fpr:-none}" >&2
  exit 1
fi

# both repos share the same release key
sudo install -m 0644 "$key" /etc/pki/rpm-gpg/RPM-GPG-KEY-denial
sudo install -m 0644 "$key" /etc/pki/rpm-gpg/RPM-GPG-KEY-droidloom
sudo rpm --import /etc/pki/rpm-gpg/RPM-GPG-KEY-denial

sudo tee /etc/yum.repos.d/denial.repo > /dev/null << 'EOL'
[denial]
name=Denial public beta
baseurl=https://packages.denialwm.org/rpm/fedora/$releasever/$basearch
enabled=1
gpgcheck=1
repo_gpgcheck=1
gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-denial
skip_if_unavailable=0
EOL

sudo tee /etc/yum.repos.d/droidloom.repo > /dev/null << 'EOL'
[droidloom]
name=Droidloom
baseurl=https://denialwm.github.io/droidloom/rpm/$basearch
enabled=1
gpgcheck=0
repo_gpgcheck=1
gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-droidloom
EOL

echo "installing..."
sudo dnf install -y --refresh denial droidloom-runtime droidloom-image

echo "Complete."
