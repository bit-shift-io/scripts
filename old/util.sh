#!/bin/bash

# Shared paths for all scripts that source this file
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# util.sh lives at the repo root (this is the scripts repo itself)
ROOT_DIR="$SCRIPT_DIR"
UTIL="$SCRIPT_DIR/util.sh"

# Shared notification function - logs to console instead of using notify-send
notify() {
    local category="$1"
    local message="$2"
    echo "$category: $message"
}

# install helper works with:
# arch:   pacman, yay, paru
# debian: apt
# fedora: dnf
# suse:   zypper

# detect the distro family from /etc/os-release
function distro {
    if grep -qiE 'fedora|rhel|centos' /etc/os-release 2>/dev/null; then
        echo "fedora"
    elif grep -qiE 'arch|manjaro|cachyos|endeavouros' /etc/os-release 2>/dev/null; then
        echo "arch"
    elif grep -qiE 'debian|ubuntu' /etc/os-release 2>/dev/null; then
        echo "debian"
    elif grep -qiE 'suse|opensuse' /etc/os-release 2>/dev/null; then
        echo "suse"
    else
        echo "unknown"
    fi
}

# raw os-release ID (e.g. manjaro) for special cases
function os_id {
    . /etc/os-release 2>/dev/null && echo "${ID:-unknown}"
}

# pick the package manager for the current distro
function detect_install_util {
    local d
    d=$(distro)
    case "${d}" in
        arch)
            for u in paru yay pacman; do
                command -v "${u}" > /dev/null 2>&1 && { echo "${u}"; return; }
            done
            ;;
        debian)
            command -v apt > /dev/null 2>&1 && { echo apt; return; }
            ;;
        fedora)
            command -v dnf > /dev/null 2>&1 && { echo dnf; return; }
            ;;
        suse)
            command -v zypper > /dev/null 2>&1 && { echo zypper; return; }
            ;;
        *)
            for u in paru yay pacman apt dnf zypper; do
                command -v "${u}" > /dev/null 2>&1 && { echo "${u}"; return; }
            done
            ;;
    esac
}

# resolve a logical package name to the actual packages for this distro.
# recognised tokens:
#   aur:<pkg>            -> install via the AUR helper (arch only)
#   copr:<proj>:<pkg>    -> enable the COPR project then install (fedora only)
#   coprrepo:<proj>:<pkg> -> enable the COPR project and import key only (fedora only)
#   repofile:<url>:<pkg> -> add a repo from a .repo URL then install (fedora only)
#   denialrepo:<pkg>     -> add Denial's signed repo then install (arch/fedora)
#   droidloomrepo        -> add Droidloom's repo then install its packages (arch/fedora)
#   gpgkey:<url|path>    -> import a GPG key (fedora only)
#   enablerepo:<name>    -> enable a repository by name (fedora only)
#   allowerasing:<pkg>   -> install with dnf --allowerasing (fedora only).
#                           Keep it on its own -i line; it lets dnf remove
#                           installed packages, so only use it where a conflict
#                           is expected (e.g. ffmpeg replacing ffmpeg-free).
#   skip:<name>          -> not available on this distro
function pkg {
    local d name
    d=$(distro)
    name="${1}"

    case "${d}:${name}" in
        arch:base-devel)                       echo "base-devel" ;;
        debian:base-devel)                     echo "build-essential" ;;
        fedora:base-devel)                     echo "@development-tools" ;;

        # openjdk for android/gradle. fedora >= 40 only ships 25 + java-latest;
        # arch/debian still carry the LTS 17/21/25. android studio bundles its own
        # jbr (jdk 21) which the flutter script prefers, this is a fallback.
        arch:openjdk-devel)                     echo "jdk17-openjdk" ;;
        debian:openjdk-devel)                   echo "default-jdk" ;;
        fedora:openjdk-devel)                   echo "java-latest-openjdk-devel" ;;

        arch:vulkan-drivers)                   echo "vulkan-radeon lib32-vulkan-radeon vulkan-intel" ;;
        debian:vulkan-drivers)                 echo "mesa-vulkan-drivers" ;;
        fedora:vulkan-drivers)                 echo "mesa-vulkan-drivers" ;;

        arch:sshfs)                            echo "sshfs" ;;
        debian:sshfs)                          echo "sshfs" ;;
        fedora:sshfs)                          echo "fuse-sshfs" ;;

        arch:cups-pdf)                         echo "aur:cups-pdf" ;;
        debian:cups-pdf)                       echo "cups-pdf" ;;
        fedora:cups-pdf)                       echo "cups-pdf" ;;

        arch:adobe-source-han-sans-cn-fonts)   echo "adobe-source-han-sans-cn-fonts" ;;
        debian:adobe-source-han-sans-cn-fonts) echo "fonts-noto-cjk" ;;
        fedora:adobe-source-han-sans-cn-fonts) echo "adobe-source-han-sans-cn-fonts" ;;

        arch:adobe-source-han-serif-cn-fonts)  echo "adobe-source-han-serif-cn-fonts" ;;
        debian:adobe-source-han-serif-cn-fonts) echo "fonts-noto-cjk" ;;
        fedora:adobe-source-han-serif-cn-fonts) echo "adobe-source-han-serif-cn-fonts" ;;

        arch:breeze-icon-theme)                echo "breeze-icons" ;;
        debian:breeze-icon-theme)              echo "breeze-icon-theme" ;;
        fedora:breeze-icon-theme)              echo "breeze-icon-theme" ;;

        arch:papirus-icon-theme)               echo "papirus-icon-theme" ;;
        debian:papirus-icon-theme)             echo "papirus-icon-theme" ;;
        fedora:papirus-icon-theme)             echo "papirus-icon-theme" ;;

        arch:gnome-extensions-app)             echo "gnome-extensions-app" ;;
        debian:gnome-extensions-app)           echo "gnome-shell-extension-manager" ;;
        fedora:gnome-extensions-app)           echo "gnome-extensions-app" ;;

        arch:fcitx5-gtk)                       echo "fcitx5-gtk" ;;
        debian:fcitx5-gtk)                     echo "fcitx5-frontend-gtk3" ;;
        fedora:fcitx5-gtk)                     echo "fcitx5-gtk" ;;

        arch:fcitx5-qt)                        echo "fcitx5-qt" ;;
        debian:fcitx5-qt)                      echo "fcitx5-frontend-qt5" ;;
        fedora:fcitx5-qt)                      echo "fcitx5-qt" ;;

        arch:yay)                              echo "aur:yay" ;;
        debian:yay)                            echo "skip:yay" ;;
        fedora:yay)                            echo "skip:yay" ;;

        arch:zed)                              echo "zed" ;;
        debian:zed)                            echo "skip:zed" ;;
        fedora:zed)                            echo "copr:pgdev/zed:zed" ;;

        arch:sourcegit)                        echo "aur:sourcegit-bin" ;;
        debian:sourcegit)                      echo "skip:sourcegit" ;;
        fedora:sourcegit)                      echo "repofile:https://codeberg.org/api/packages/yataro/rpm.repo:sourcegit" ;;

        arch:denial)                           echo "denialrepo:denial" ;;
        fedora:denial)                         echo "denialrepo:denial" ;;
        *:denial)                              echo "skip:denial" ;;

        arch:droidloom)                        echo "droidloomrepo" ;;
        fedora:droidloom)                      echo "droidloomrepo" ;;
        *:droidloom)                           echo "skip:droidloom" ;;

        arch:binder_linux-dkms)                echo "aur:binder_linux-dkms" ;;
        *:binder_linux-dkms)                   echo "skip:binder_linux-dkms" ;;

        arch:binder_linux-dkms-git)            echo "aur:binder_linux-dkms-git" ;;
        *:binder_linux-dkms-git)               echo "skip:binder_linux-dkms-git" ;;

        arch:brother-mfc-j4440dw)              echo "aur:brother-mfc-j4440dw" ;;
        *:brother-mfc-j4440dw)                 echo "skip:brother-mfc-j4440dw" ;;

        arch:coolercontrol-bin)                echo "aur:coolercontrol-bin" ;;
        *:coolercontrol-bin)                   echo "skip:coolercontrol-bin" ;;

        arch:noctalia-shell)                   echo "aur:noctalia-shell" ;;
        *:noctalia-shell)                      echo "skip:noctalia-shell" ;;

        arch:qt6-heic-image-plugin)            echo "aur:qt6-heic-image-plugin" ;;
        *:qt6-heic-image-plugin)               echo "skip:qt6-heic-image-plugin" ;;

        arch:libheif)                          echo "libheif" ;;
        debian:libheif)                        echo "libheif1" ;;
        fedora:libheif)                        echo "libheif" ;;

        arch:libxkbcommon)                     echo "libxkbcommon" ;;
        debian:libxkbcommon)                   echo "libxkbcommon-dev" ;;
        fedora:libxkbcommon)                   echo "libxkbcommon-devel" ;;
        suse:libxkbcommon)                     echo "libxkbcommon-devel" ;;

        fedora:imagemagick-heic)               echo "ImageMagick-heic" ;;
        *:imagemagick-heic)                    echo "skip:imagemagick-heic" ;;

        arch:imagemagick)                      echo "imagemagick" ;;
        debian:imagemagick)                    echo "imagemagick" ;;
        fedora:imagemagick)                    echo "ImageMagick" ;;

        fedora:rpmfusion-fedora)               echo "rpmfusion-fedora" ;;
        *:rpmfusion-fedora)                    echo "skip:rpmfusion-fedora" ;;

        fedora:libheif-freeworld)              echo "libheif-freeworld" ;;
        *:libheif-freeworld)                   echo "skip:libheif-freeworld" ;;

        arch:radeon-profile-daemon-git)        echo "aur:radeon-profile-daemon-git" ;;
        *:radeon-profile-daemon-git)           echo "skip:radeon-profile-daemon-git" ;;

        arch:radeon-profile-git)               echo "aur:radeon-profile-git" ;;
        *:radeon-profile-git)                  echo "skip:radeon-profile-git" ;;

        arch:rtl88x2bu-dkms-git)               echo "aur:rtl88x2bu-dkms-git" ;;
        *:rtl88x2bu-dkms-git)                  echo "skip:rtl88x2bu-dkms-git" ;;

        arch:virtualbox-ext-oracle)            echo "aur:virtualbox-ext-oracle" ;;
        *:virtualbox-ext-oracle)               echo "skip:virtualbox-ext-oracle" ;;

        # dnf4 name kept as the logical key; resolves to the dnf5 native plugin
        fedora:python3-dnf-plugin-local)       echo "libdnf5-plugin-local" ;;
        *:python3-dnf-plugin-local)            echo "skip:python3-dnf-plugin-local" ;;

        fedora:lact)                           echo "copr:ilyaz/LACT:lact" ;;

        debian:python-dbus)                    echo "python3-dbus" ;;
        fedora:python-dbus)                    echo "python3-dbus" ;;

        debian:libcec)                         echo "libcec4" ;;

        fedora:retroarch-assets-ozone)         echo "retroarch-assets" ;;
        fedora:retroarch-assets-xmb)           echo "retroarch-assets" ;;

        arch:opencode)                         echo "opencode" ;;
        fedora:opencode)                       echo "copr:sureclaw/opencode:opencode" ;;
        *:opencode)                            echo "skip:opencode" ;;

        arch:yt-dlp)                           echo "yt-dlp" ;;
        debian:yt-dlp)                         echo "yt-dlp" ;;
        fedora:yt-dlp)                         echo "yt-dlp" ;;

        arch:deno)                             echo "deno" ;;
        debian:deno)                           echo "curl-install:https://deno.land/install.sh" ;;
        fedora:deno)                           echo "curl-install:https://deno.land/install.sh" ;;

        *:manjaro-asian-input-support-fcitx5)
            if [[ "$(os_id)" == "manjaro" ]]; then
                echo "manjaro-asian-input-support-fcitx5"
            else
                echo "skip:manjaro-asian-input-support-fcitx5"
            fi
            ;;

        # flutter linux desktop toolchain. flutter doctor wants clang/cmake/
        # ninja/pkg-config (installed separately), gtk3 dev headers, liblzma,
        # libstdc++ and eglinfo (from the mesa demo tools) for driver info.
        arch:gtk3-dev)                         echo "gtk3" ;;
        debian:gtk3-dev)                       echo "libgtk-3-dev" ;;
        fedora:gtk3-dev)                       echo "gtk3-devel" ;;
        suse:gtk3-dev)                         echo "gtk3-devel" ;;

        arch:liblzma-dev)                      echo "xz" ;;
        debian:liblzma-dev)                    echo "liblzma-dev" ;;
        fedora:liblzma-dev)                    echo "xz-devel" ;;
        suse:liblzma-dev)                      echo "xz-devel" ;;

        arch:libstdc++-dev)                    echo "gcc" ;;
        debian:libstdc++-dev)                  echo "libstdc++-12-dev" ;;
        fedora:libstdc++-dev)                  echo "libstdc++-devel" ;;
        suse:libstdc++-dev)                    echo "libstdc++-devel" ;;

        arch:pkg-config)                       echo "pkgconf" ;;
        debian:pkg-config)                     echo "pkg-config" ;;
        fedora:pkg-config)                     echo "pkgconf-pkg-config" ;;
        suse:pkg-config)                       echo "pkgconf" ;;

        arch:mesa-utils)                       echo "mesa-utils" ;;
        debian:mesa-utils)                     echo "mesa-utils" ;;
        fedora:mesa-utils)                     echo "egl-utils glx-utils" ;;
        suse:mesa-utils)                       echo "Mesa-demo-egl" ;;

        *)                                     echo "${name}" ;;
    esac
}

# clone a git repo, build it with cargo --release and copy the binary
# into ~/.local/bin:  util.sh -b <repo_url> <binary_name>
function build_rust_app {
    local repo bin build_dir
    repo="${1}"
    bin="${2}"

    echo "Building and installing ${bin}..."
    build_dir=$(mktemp -d)

    git clone "${repo}" "${build_dir}"
    cargo build --release --manifest-path "${build_dir}/Cargo.toml"

    mkdir -p "${HOME}/.local/bin"
    # write to a temp name then rename: cp in-place fails with
    # "Text file busy" if the binary is currently running, mv does not
    cp "${build_dir}/target/release/${bin}" "${HOME}/.local/bin/.${bin}.new"
    mv -f "${HOME}/.local/bin/.${bin}.new" "${HOME}/.local/bin/${bin}"
    rm -rf "${build_dir}"

    echo "${bin} binary installed to ${HOME}/.local/bin/${bin}"
}

function main {
    type="${1}"
    shift

    if [[ "${type}" == "-d" ]]; then
        distro
        return
    fi

    if [[ "${type}" == "-b" ]]; then
        build_rust_app "$@"
        return
    fi

    install_util=$(detect_install_util)
    echo "distro: $(distro)"
    echo "found: ${install_util}"

    # resolve logical package names to distro specific ones
    local resolved=()
    for arg in "$@"; do
        read -ra pkgs <<< "$(pkg "${arg}")"
        resolved+=("${pkgs[@]}")
    done

    case ${type} in
        '-i') install "${install_util}" "${resolved[@]}" ;;

        '-r') remove "${install_util}" "${resolved[@]}" ;;

        *)    echo "unknown" ;;
    esac
}

# A fresh Fedora ISO ships the release-repo Qt/KDE versions, while `updates`
# usually already has a newer Qt minor. Installing an app that links the newer
# Qt (keepassxc, libreoffice, qbittorrent, ...) then makes dnf replace the
# running Qt/KF6/Plasma stack mid-session: QML errors, and a desktop that may
# not come back. Rather than blocking every install on a stale system, dry-run
# the actual transaction and only refuse when it would move the stack.
# Prints the offending packages; set SKIP_KDE_UPDATE_CHECK=1 to bypass.
function dnf_install_touches_kde {
    command -v dnf > /dev/null 2>&1 || return 1

    local out
    out=$(dnf install --assumeno "$@" 2>/dev/null || true)
    grep -E '^[[:space:]]+(qt6-|kf6-|plasma-|libplasma|kwin)' <<< "${out}"
}

# ask a yes/no question. default is "n" unless the second arg is "y".
# EOF (piped / non-interactive) counts as No even when the default is yes.
function confirm {
    local prompt="${1}" default="${2:-n}" reply=""

    if [[ "${default}" == "y" ]]; then
        read -r -p "${prompt} [Y/n] " reply || { echo; return 1; }
    else
        read -r -p "${prompt} [y/N] " reply || reply=""
    fi

    if [[ -z "${reply}" ]]; then
        [[ "${default}" == "y" ]]
        return
    fi
    [[ "${reply}" =~ ^[Yy]([Ee][Ss])?$ ]]
}

# Count down, then the caller reboots. Gives the user a chance to cancel
# (Ctrl+C) if they still have work open. REBOOT_DELAY=0 skips the wait.
function reboot_countdown {
    local secs="${1:-${REBOOT_DELAY:-15}}"
    [[ "${secs}" -gt 0 ]] || return 0

    echo "Rebooting in ${secs}s. Press Ctrl+C to cancel."
    local i
    for (( i = secs; i > 0; i-- )); do
        printf '\r  %2ds ' "${i}"
        sleep 1
    done
    printf '\n'
}


# run a command up to N times with a delay between attempts. Repo setup talks
# to mirrors and COPR over the network, where one TLS hiccup should not abort
# the whole script (every caller here is idempotent).
function retry {
    local attempts="${1}" delay="${2}" i
    shift 2
    for (( i = 1; i <= attempts; i++ )); do
        "$@" && return 0
        if (( i < attempts )); then
            echo "retrying in ${delay}s (attempt ${i}/${attempts})..." >&2
            sleep "${delay}"
        fi
    done
    return 1
}

# Import an RPM GPG key from a URL. rpm's own URL helper gives up on a single
# TLS hiccup, so fetch it with curl (which retries) and import the local file.
# Callers warn and continue on failure instead of aborting repo setup.
function import_gpg_key {
    local url="${1}" tmp
    tmp=$(mktemp) || return 1
    if retry 3 3 curl -fsSL --connect-timeout 20 --max-time 60 "${url}" -o "${tmp}" \
        && sudo rpm --import "${tmp}"; then
        rm -f "${tmp}"
        return 0
    fi
    rm -f "${tmp}"
    echo "warning: could not import GPG key: ${url}" >&2
    echo "warning: run 'sudo rpm --import ${url}' when the network is back" >&2
    return 1
}

# Download and fingerprint-check Denial's release signing key to <path>.
function fetch_denial_key {
    local key_file="${1}"
    local key_url='https://packages.denialwm.org/denial-repo-key.asc'
    local expected='AE4108FA5E91E26BE0EE331E0F5B3AD16E023091'
    local actual

    if ! retry 3 3 curl -fsSL --connect-timeout 20 --max-time 60 \
        "${key_url}" -o "${key_file}"; then
        echo "error: could not download the Denial signing key" >&2
        return 1
    fi

    actual=$(gpg --batch --show-keys --with-colons --fingerprint "${key_file}" 2>/dev/null \
        | awk -F: '$1 == "pub" { keys++ } $1 == "fpr" && fpr == "" { fpr = toupper($10) } END { if (keys == 1 && fpr != "") print fpr }')
    if [[ "${actual}" != "${expected}" ]]; then
        echo "error: unexpected Denial signing key: ${actual:-none}" >&2
        return 1
    fi
}

# Configure Denial's signed package repository, pinned to its release key.
# See https://github.com/denialwm/denial for the upstream setup script.
function add_denial_repo {
    local key_file repo_file

    key_file=$(mktemp) || return 1
    if ! fetch_denial_key "${key_file}"; then
        rm -f "${key_file}"
        return 1
    fi

    case "$(distro)" in
        arch)
            sudo pacman-key --add "${key_file}" \
                || { rm -f "${key_file}"; echo "error: could not add Denial signing key" >&2; return 1; }
            sudo pacman-key --lsign-key 'AE4108FA5E91E26BE0EE331E0F5B3AD16E023091' \
                || { rm -f "${key_file}"; echo "error: could not trust Denial signing key" >&2; return 1; }
            if ! grep -q '^\[denial\]$' /etc/pacman.conf; then
                if ! sudo tee -a /etc/pacman.conf > /dev/null <<'EOF'

[denial]
SigLevel = Required TrustedOnly
Server = https://packages.denialwm.org/arch/$arch
EOF
                then
                    rm -f "${key_file}"
                    echo "error: could not add Denial repository to /etc/pacman.conf" >&2
                    return 1
                fi
            fi
            ;;
        fedora)
            repo_file=$(mktemp) || { rm -f "${key_file}"; return 1; }
            cat > "${repo_file}" <<'EOF'
[denial]
name=Denial public beta
baseurl=https://packages.denialwm.org/rpm/fedora/$releasever/$basearch
enabled=1
gpgcheck=1
repo_gpgcheck=1
gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-denial
skip_if_unavailable=0
EOF
            if ! sudo install -d -m 0755 /etc/pki/rpm-gpg /etc/yum.repos.d \
                || ! sudo install -m 0644 "${key_file}" /etc/pki/rpm-gpg/RPM-GPG-KEY-denial \
                || ! sudo rpm --import /etc/pki/rpm-gpg/RPM-GPG-KEY-denial \
                || ! sudo install -m 0644 "${repo_file}" /etc/yum.repos.d/denial.repo; then
                rm -f "${key_file}" "${repo_file}"
                echo "error: could not configure the Denial repository" >&2
                return 1
            fi
            rm -f "${repo_file}"
            ;;
        *)
            rm -f "${key_file}"
            echo "error: Denial repository is not supported on $(distro)" >&2
            return 1
            ;;
    esac

    rm -f "${key_file}"
}

# Configure Droidloom's package repository. The Arch packages are unsigned
# over HTTPS; Fedora uses the same signed release key as Denial.
# See https://github.com/denialwm/droidloom for the upstream setup script.
function add_droidloom_repo {
    local repo_file key_file

    repo_file=$(mktemp) || return 1

    case "$(distro)" in
        arch)
            cat > "${repo_file}" <<'EOF'
[droidloom]
# Droidloom currently publishes unsigned packages over HTTPS.
SigLevel = Never
Server = https://denialwm.github.io/droidloom/$arch
CacheServer = https://github.com/denialwm/droidloom/releases/download/packages
EOF
            if ! sudo install -m 0644 "${repo_file}" /etc/pacman.d/droidloom.conf; then
                rm -f "${repo_file}"
                echo "error: could not write /etc/pacman.d/droidloom.conf" >&2
                return 1
            fi
            if ! grep -qxF 'Include = /etc/pacman.d/droidloom.conf' /etc/pacman.conf; then
                if ! sudo cp -p /etc/pacman.conf /etc/pacman.conf.droidloom.bak \
                    || ! printf '\nInclude = %s\n' /etc/pacman.d/droidloom.conf | sudo tee -a /etc/pacman.conf > /dev/null; then
                    rm -f "${repo_file}"
                    echo "error: could not add Droidloom include to /etc/pacman.conf" >&2
                    return 1
                fi
            fi
            ;;
        fedora)
            key_file=$(mktemp) || { rm -f "${repo_file}"; return 1; }
            if ! fetch_denial_key "${key_file}"; then
                rm -f "${key_file}" "${repo_file}"
                return 1
            fi
            cat > "${repo_file}" <<'EOF'
[droidloom]
name=Droidloom
baseurl=https://denialwm.github.io/droidloom/rpm/$basearch
enabled=1
gpgcheck=0
repo_gpgcheck=1
gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-droidloom
EOF
            if ! sudo install -d -m 0755 /etc/pki/rpm-gpg /etc/yum.repos.d \
                || ! sudo install -m 0644 "${key_file}" /etc/pki/rpm-gpg/RPM-GPG-KEY-droidloom \
                || ! sudo rpm --import /etc/pki/rpm-gpg/RPM-GPG-KEY-droidloom \
                || ! sudo install -m 0644 "${repo_file}" /etc/yum.repos.d/droidloom.repo; then
                rm -f "${key_file}" "${repo_file}"
                echo "error: could not configure the Droidloom repository" >&2
                return 1
            fi
            rm -f "${key_file}"
            ;;
        *)
            rm -f "${repo_file}"
            echo "error: Droidloom repository is not supported on $(distro)" >&2
            return 1
            ;;
    esac

    rm -f "${repo_file}"
}

function install {
    local bin="${1}"
    shift

    # --allowerasing is never passed globally: it lets dnf erase any installed
    # package to satisfy a request, which can strip the desktop. Opt in per
    # package with the allowerasing:<pkg> token (see the token list in pkg()).
    # Only ffmpeg needs it: RPM Fusion's ffmpeg hard-conflicts with Fedora's
    # ffmpeg-free libs and cannot install without removing them.
    local -a dnf_erase=()

    # Refuse a transaction that would swap the Qt/KDE stack under a running
    # desktop (see dnf_install_touches_kde). Repo plumbing is exempt so COPRs,
    # keys and the RPM Fusion release RPMs still work on a stale system.
    if [[ "${bin}" == "dnf" && "${SKIP_KDE_UPDATE_CHECK:-0}" != "1" ]]; then
        local -a stack_check=()
        local item
        for item in "$@"; do
            case "${item}" in
                allowerasing:*) stack_check+=("${item#allowerasing:}") ;;
                skip:*|aur:*|gpgkey:*|enablerepo:*|coprrepo:*|repofile:*|denialrepo:*|droidloomrepo|rpmfusion-fedora|curl-install:*) ;;
                *) stack_check+=("${item}") ;;
            esac
        done
        if (( ${#stack_check[@]} > 0 )); then
            local stack
            stack=$(dnf_install_touches_kde "${stack_check[@]}" || true)
            if [[ -n "${stack}" ]]; then
                echo "This install would replace the running Qt/KDE stack:" >&2
                echo "${stack}" >&2
                echo "Run 'sudo dnf upgrade --refresh -y', reboot, then re-run this." >&2
                echo "(set SKIP_KDE_UPDATE_CHECK=1 to bypass)" >&2
                return 1
            fi
        fi
    fi

    for item in "$@"; do
        if [[ "${bin}" == "dnf" && "${item}" == allowerasing:* ]]; then
            dnf_erase=(--allowerasing)
            item="${item#allowerasing:}"
        fi

        case "${item}" in
            skip:*)
                echo "skip ${item#skip:}: not available on $(distro)"
                ;;
            aur:*)
                case "${bin}" in
                    'paru'|'yay')
                        ${bin} -S --noconfirm --needed "${item#aur:}"
                        ;;
                    *)
                        echo "skip ${item#aur:}: AUR package, needs paru/yay"
                        ;;
                esac
                ;;
            copr:*)
                if [[ "${bin}" == "dnf" ]]; then
                    local repo="${item#copr:}"
                    local pkgname="${repo#*:}"
                    repo="${repo%%:*}"
                    retry 3 3 sudo ${bin} copr enable -y "${repo}"
                    # Import the COPR repo's GPG key into the RPM database
                    local repo_file gpgkey
                    repo_file=$(find /etc/yum.repos.d -maxdepth 1 -name "_copr*${repo/\//:}*.repo" 2>/dev/null | head -1)
                    if [[ -f "${repo_file}" ]]; then
                        gpgkey=$(grep -E '^gpgkey=' "${repo_file}" | cut -d= -f2- | head -1)
                        if [[ -n "${gpgkey}" ]]; then
                            import_gpg_key "${gpgkey}" || true
                        fi
                    fi
                    sudo ${bin} install -y "${pkgname}"
                else
                    echo "skip ${item}: COPR only"
                fi
                ;;
            coprrepo:*)
                if [[ "${bin}" == "dnf" ]]; then
                    local repo="${item#coprrepo:}"
                    repo="${repo%%:*}"
                    retry 3 3 sudo ${bin} copr enable -y "${repo}"
                    # Import the COPR repo's GPG key into the RPM database
                    local repo_file gpgkey
                    repo_file=$(find /etc/yum.repos.d -maxdepth 1 -name "_copr*${repo/\//:}*.repo" 2>/dev/null | head -1)
                    if [[ -f "${repo_file}" ]]; then
                        gpgkey=$(grep -E '^gpgkey=' "${repo_file}" | cut -d= -f2- | head -1)
                        if [[ -n "${gpgkey}" ]]; then
                            import_gpg_key "${gpgkey}" || true
                        fi
                    fi
                else
                    echo "skip ${item}: COPR only"
                fi
                ;;
            repofile:*)
                if [[ "${bin}" == "dnf" ]]; then
                    local rpurl="${item#repofile:}"
                    local rppkg="${rpurl##*:}"
                    rpurl="${rpurl%:*}"
                    sudo ${bin} config-manager addrepo --from-repofile="${rpurl}"
                    sudo ${bin} install -y "${rppkg}"
                else
                    echo "skip ${item}: repo file only"
                fi
                ;;
            denialrepo:*)
                local denial_pkg="${item#denialrepo:}"
                case "${bin}" in
                    dnf)
                        add_denial_repo || return 1
                        sudo ${bin} install -y "${denial_pkg}" || return 1
                        ;;
                    pacman|paru|yay)
                        add_denial_repo || return 1
                        sudo pacman -Sy --noconfirm --needed "${denial_pkg}" || return 1
                        ;;
                    *)
                        echo "skip ${item}: Denial repo is not supported on $(distro)"
                        ;;
                esac
                ;;
            droidloomrepo)
                local droidloom_pkgs=(droidloom-runtime droidloom-image)
                case "${bin}" in
                    dnf)
                        add_droidloom_repo || return 1
                        sudo ${bin} install --refresh -y "${droidloom_pkgs[@]}" || return 1
                        ;;
                    pacman|paru|yay)
                        add_droidloom_repo || return 1
                        sudo pacman -Syu --noconfirm --needed "${droidloom_pkgs[@]}" || return 1
                        ;;
                    *)
                        echo "skip ${item}: Droidloom repo is not supported on $(distro)"
                        ;;
                esac
                ;;
            rpmfusion-fedora)
                if [[ "${bin}" == "dnf" ]]; then
                    local fedora_ver
                    fedora_ver=$(rpm -E %fedora)
                    retry 3 3 sudo ${bin} install -y \
                        https://mirrors.rpmfusion.org/free/fedora/rpmfusion-free-release-${fedora_ver}.noarch.rpm \
                        https://mirrors.rpmfusion.org/nonfree/fedora/rpmfusion-nonfree-release-${fedora_ver}.noarch.rpm
                    # Import RPM Fusion GPG keys for package verification. Ask
                    # the installed package where its keys are: Fedora 45 moved
                    # them from /etc/pki/rpm-gpg to /usr/share/pki/rpm-gpg.
                    local key keyfile
                    for key in free nonfree; do
                        keyfile=$(rpm -ql "rpmfusion-${key}-release" 2>/dev/null \
                            | grep -E "/RPM-GPG-KEY-rpmfusion-${key}-fedora-${fedora_ver}$" \
                            | head -1 || true)
                        if [[ -n "${keyfile}" ]]; then
                            sudo rpm --import "${keyfile}" \
                                || echo "warning: could not import ${keyfile}" >&2
                        else
                            echo "warning: RPM Fusion ${key} key not found for Fedora ${fedora_ver}" >&2
                        fi
                    done
                else
                    echo "skip rpmfusion-fedora: dnf only"
                fi
                ;;
            gpgkey:*)
                local key="${item#gpgkey:}"
                if [[ "${bin}" == "dnf" ]]; then
                    sudo rpm --import "${key}"
                else
                    echo "skip gpgkey: not supported on $(distro)"
                fi
                ;;
            enablerepo:*)
                local repo="${item#enablerepo:}"
                if [[ "${bin}" == "dnf" ]]; then
                    if [[ "${repo}" == */* || "${repo}" == *:* ]]; then
                        # COPR spec - enable and import key
                        local copr_repo="${repo}"
                        if [[ "${copr_repo}" == copr:* ]]; then
                            copr_repo="${copr_repo#copr:}"
                        fi
                        retry 3 3 sudo ${bin} copr enable -y "${copr_repo}"
                        # Import the COPR repo's GPG key into the RPM database
                        local repo_file gpgkey
                        repo_file=$(find /etc/yum.repos.d -maxdepth 1 -name "_copr*${copr_repo/\//:}*.repo" 2>/dev/null | head -1)
                        if [[ -f "${repo_file}" ]]; then
                            gpgkey=$(grep -E '^gpgkey=' "${repo_file}" | cut -d= -f2- | head -1)
                            if [[ -n "${gpgkey}" ]]; then
                                import_gpg_key "${gpgkey}" || true
                            fi
                        fi
                    else
                        sudo ${bin} config-manager enable "${repo}"
                    fi
                else
                    echo "skip ${item}: not supported on $(distro)"
                fi
                ;;
            curl-install:*)
                local url="${item#curl-install:}"
                curl -fsSL "${url}" | sh
                ;;
            *)
                case "${bin}" in
                    'pacman')
                        sudo ${bin} -S --noconfirm --needed "${item}"
                        ;;
                    'paru'|'yay')
                        ${bin} -S --noconfirm --needed "${item}"
                        ;;
                    'zypper')
                        sudo ${bin} -n install "${item}"
                        ;;
                    'apt')
                        sudo ${bin} install -y "${item}"
                        ;;
                    'dnf')
                        sudo ${bin} install -y "${dnf_erase[@]}" "${item}"
                        ;;
                    *)
                        echo "unknown"
                        ;;
                esac
                ;;
        esac
    done
}

function remove {
    local bin="${1}"
    shift

    for item in "$@"; do
        case "${item}" in
            skip:*)
                echo "skip ${item#skip:}: not available on $(distro)"
                ;;
            aur:*)
                case "${bin}" in
                    'paru'|'yay')
                        ${bin} -Rs --noconfirm "${item#aur:}"
                        ;;
                    'pacman')
                        sudo ${bin} -Rs --noconfirm "${item#aur:}"
                        ;;
                    *)
                        echo "skip ${item#aur:}: AUR package, needs paru/yay"
                        ;;
                esac
                ;;
            copr:*)
                if [[ "${bin}" == "dnf" ]]; then
                    local pkgname="${item#copr:}"
                    pkgname="${pkgname#*:}"
                    sudo ${bin} remove -y "${pkgname}"
                else
                    echo "skip ${item}: COPR only"
                fi
                ;;
            repofile:*)
                if [[ "${bin}" == "dnf" ]]; then
                    local rppkg="${item##*:}"
                    sudo ${bin} remove -y "${rppkg}"
                else
                    echo "skip ${item}: repo file only"
                fi
                ;;
            denialrepo:*)
                local denial_pkg="${item#denialrepo:}"
                case "${bin}" in
                    dnf)
                        sudo ${bin} remove -y "${denial_pkg}" || return 1
                        ;;
                    pacman|paru|yay)
                        sudo pacman -Rs --noconfirm "${denial_pkg}" || return 1
                        ;;
                    *)
                        echo "skip ${item}: Denial repo is not supported on $(distro)"
                        ;;
                esac
                ;;
            droidloomrepo)
                local droidloom_pkgs=(droidloom-runtime droidloom-image)
                case "${bin}" in
                    dnf)
                        sudo ${bin} remove -y "${droidloom_pkgs[@]}" || return 1
                        ;;
                    pacman|paru|yay)
                        sudo pacman -Rs --noconfirm "${droidloom_pkgs[@]}" || return 1
                        ;;
                    *)
                        echo "skip ${item}: Droidloom repo is not supported on $(distro)"
                        ;;
                esac
                ;;
            *)
                case "${bin}" in
                    'pacman')
                        sudo ${bin} -Rs --noconfirm "${item}"
                        ;;
                    'paru'|'yay')
                        ${bin} -Rs --noconfirm "${item}"
                        ;;
                    'zypper')
                        sudo ${bin} -n rm "${item}"
                        ;;
                    'apt')
                        sudo ${bin} remove -y "${item}"
                        ;;
                    'dnf')
                        sudo ${bin} remove -y "${item}"
                        ;;
                    *)
                        echo "unknown"
                        ;;
                esac
                ;;
        esac
    done
}

# pass all args
# Only run main if executed directly, not when sourced
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    main "$@"
fi
