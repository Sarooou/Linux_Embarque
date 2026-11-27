#!/bin/bash

# Exit immediately if a command exits with a non-zero status.
set -e

# --- Configuration ---
CONTAINER_VERSION="1.0"
CONTAINER_HOSTNAME="linuxemb-container"
CONTAINER_IMAGE="${CONTAINER_HOSTNAME}:${CONTAINER_VERSION}"
CONTAINERFILE_PATH="Containerfile"
PROJECT_PATH=$(pwd -P)
ENGINE="docker"

# --- Help Function ---
display_help() {
    echo "Usage: $0 [-h] [-P] <command>"
    echo ""
    echo "Builds and/or runs the development container."
    echo ""
	echo "Arguments:"
    echo "  command            Optional. Command to run inside the container."
    echo "                     If not given, start a shell session."
    echo ""
    echo "Options:"
    echo "  -h                 Display this help message and exit."
    echo "  -P                 Use podman instead of docker."
    echo "  -b                 Force a build of container, even if already built."
    exit 0
}

# --- Argument Parser ---
while getopts "hgPb" arg; do
	case $arg in
		h)
			display_help
			exit
			;;
		P)
			ENGINE="podman"
			;;
		b)
			BUILD="force"
			;;
		*)
			display_help
			exit -1
			;;
	esac
done
shift $(($OPTIND - 1))

# --- Build Step ---
if [[ -n "$BUILD" || -z "$($ENGINE images $CONTAINER_IMAGE --quiet)" ]]; then
	# Pass the host user's UID and GID as build arguments (for permissions)
	echo "Building container image '${CONTAINER_IMAGE}' ..."
	$ENGINE build --build-arg UID=$(id -u) --build-arg GID=$(id -g) \
		-t "${CONTAINER_IMAGE}" -f "${CONTAINERFILE_PATH}" $(dirname $0)
fi

# --- Run container image ---
if [[ $ENGINE == "podman" ]]; then
	RUN_OPTS="$RUN_OPTS --userns=keep-id"
fi

echo "Run container image ..."
$ENGINE run --rm -it \
	-v "${PROJECT_PATH}:/workdir" \
	$RUN_OPTS \
	-h ${CONTAINER_HOSTNAME} \
	"${CONTAINER_IMAGE}" \
	"$@"

echo "Container exited."
