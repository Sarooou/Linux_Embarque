#!/bin/bash

set -euo pipefail


# ---------- Repositery Versions ----------

OE_CORE_URL="${OE_CORE_URL:-https://git.openembedded.org/openembedded-core}"
OE_CORE_BRANCH="wrynose"
OE_CORE_REV="${OE_CORE_REV-0f03c732a0a2d0506b41b1abe60b3f368b2300dc}"

BITBAKE_URL="${BITBAKE_URL:-https://git.openembedded.org/bitbake}"
BITBAKE_BRANCH="2.18"
BITBAKE_REV="${BITBAKE_REV-}"

META_OE_URL="${META_OE_URL:-https://git.openembedded.org/meta-openembedded}"
META_OE_BRANCH="wrynose"
META_OE_REV="${META_OE_REV-f28a144aa0a0ae05ca2ee91e1aef6aa05f6a12db}"

META_ARM_URL="${META_ARM_URL:-https://git.yoctoproject.org/meta-arm}"
META_ARM_BRANCH="wrynose"
META_ARM_REV="${META_ARM_REV-673e8d7c5dcd14de58092eb73e6ecc5eee5c1735}"


# ---------- Useful Functions ----------
step() { printf '\n== %s\n' "$*"; }
info() { printf '   %s\n' "$*"; }
fail() { printf '\nERROR : %s\n' "$*" >&2; exit 1; }

clone_layer() {
	local dir="$1" url="$2" branch="$3" rev="$4"

	if [ -d "$dir/.git" ]; then
		info "[already here] $dir"
		return
	fi
	if [ -e "$dir" ]; then
		fail "$dir isn't git repository"
	fi
	info "clone of $dir (branch $branch)..."
	git clone --quiet --branch "$branch" "$url" "$dir"
	if [ -n "$rev" ]; then
		if ! git -C "$dir" checkout --quiet "$rev" 2>/dev/null; then
			rm -rf "$dir"  # évite de laisser un dépôt à la mauvaise révision
			fail "$rev not found in $url (branch $branch)."
		fi
		info "rev fixed : ${rev:0:12}"
	fi
}

# ---------- 0. Project's Folder ----------
cd "$(dirname "$0")"
PROJECT_DIR="$(pwd -P)"

step "Project's Name : $PROJECT_DIR"

missing=""
for f in tools/Containerfile tools/run-linuxemb-container.sh meta-epita; do
	[ -e "$f" ] || missing="$missing $f"
done
if [ -n "$missing" ]; then
	fail "Missed : $missing"
fi
chmod +x tools/run-linuxemb-container.sh

# ---------- 1. PC Tools ----------
step "PC Tools"
if [ "${SKIP_HOST_PACKAGES:-0}" = "1" ]; then
	info "ignore (SKIP_HOST_PACKAGES=1)"
elif command -v apt-get >/dev/null 2>&1; then
	sudo apt-get update -qq
	sudo apt-get install -y -qq docker.io git bmap-tools minicom picocom \
		device-tree-compiler zip unzip
	sudo systemctl enable --now docker >/dev/null 2>&1 || true
else
	info "apt-get not found"
fi

ME="$(id -un)"
groups_changed=0
for g in docker dialout; do
	if getent group "$g" >/dev/null 2>&1 && ! id -nG "$ME" | tr ' ' '\n' | grep -qx "$g"; then
		sudo usermod -aG "$g" "$ME"
		info "$ME addes to group $g"
		groups_changed=1
	fi
done

if ! docker info >/dev/null 2>&1; then
	if [ "$groups_changed" = "1" ]; then
		cat <<EOF

Restart session and start ./setup.sh again
EOF
		exit 0
	fi
	fail "No answer from Docker"
fi
info "docker works"


# ---------- 2. Yocto's Layers ----------
step "Yocto's Layers (inside $PROJECT_DIR)"
clone_layer openembedded-core "$OE_CORE_URL" "$OE_CORE_BRANCH" "$OE_CORE_REV"
clone_layer bitbake "$BITBAKE_URL" "$BITBAKE_BRANCH" "$BITBAKE_REV"
clone_layer meta-openembedded "$META_OE_URL" "$META_OE_BRANCH" "$META_OE_REV"
clone_layer meta-arm "$META_ARM_URL" "$META_ARM_BRANCH" "$META_ARM_REV"


# ---------- 3. Build Configuration ----------
step "Build Configuration"

cat > .setup-build.sh <<'INNER'
#!/bin/bash
set -e

ROOT="${WORKDIR_ROOT:-/workdir}"
cd "$ROOT"

set +u
# shellcheck disable=SC1091
source openembedded-core/oe-init-build-env >/dev/null
set -u

echo "   Active Layers :"
current="$(bitbake-layers show-layers 2>/dev/null | awk '$2 ~ /^\// {print $2}')"

# Order : meta-oe, meta-arm-toolchain, meta-arm, meta-epita.
for layer in \
	"$ROOT/meta-openembedded/meta-oe" \
	"$ROOT/meta-arm/meta-arm-toolchain" \
	"$ROOT/meta-arm/meta-arm" \
	"$ROOT/meta-epita"; do
	[ -d "$layer" ] || { echo "ERROR : $layer not found" >&2; exit 1; }
	if printf '%s\n' "$current" | grep -qxF "$layer"; then
		echo "   [already ON] $layer"
	else
		bitbake-layers add-layer "$layer" >/dev/null
		echo "   [added]     $layer"
	fi
done

CONF="$ROOT/build/conf/local.conf"
echo "   local.conf :"

# ensure_line <regexmotif> <line to add>
ensure_line() {
	if grep -qE "$1" "$CONF"; then
		echo "   [already added] $2"
	else
		printf '%s\n' "$2" >> "$CONF"
		echo "   [added]     $2"
	fi
}

if ! grep -q 'setup.sh' "$CONF"; then
	printf '\n# ---------- Weather Station Project ----------\n' >> "$CONF"
fi
ensure_line '^MACHINE = ' 'MACHINE = "bananapi-m2-zero"'
ensure_line '^INIT_MANAGER' 'INIT_MANAGER = "mdev-busybox"'
ensure_line '^EXTRA_IMAGE_FEATURES' \
	'EXTRA_IMAGE_FEATURES ?= "allow-empty-password empty-root-password allow-root-login"'
ensure_line '^IMAGE_INSTALL:append.*i2c-tools' 'IMAGE_INSTALL:append = " i2c-tools"'

echo
bitbake-layers show-layers 2>/dev/null | awk '$2 ~ /^\// || $1 == "layer"'
INNER
chmod +x .setup-build.sh
trap 'rm -f .setup-build.sh' EXIT

./tools/run-linuxemb-container.sh bash /workdir/.setup-build.sh

# ---------- End ----------
step "Environnement's ready"
cat <<'EOF'
To build the image :

    ./tools/run-linuxemb-container.sh                    # Open Container
    cd /workdir
    source openembedded-core/oe-init-build-env
    bitbake weather-station-image                  # Can be long the first time
EOF