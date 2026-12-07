#!/usr/bin/env bash
#
# Module: docker
# Docker CE from Docker's apt repository (replaces `get.docker.com | bash`),
# the docker group, and the NVIDIA container runtime when an NVIDIA GPU is
# present.

DOCKER_PACKAGES=(
    docker-ce
    docker-ce-cli
    containerd.io
    docker-buildx-plugin
    docker-compose-plugin
)

DOCKER_KEYRING=/etc/apt/keyrings/docker.asc
DOCKER_SOURCE=/etc/apt/sources.list.d/docker.sources

NVIDIA_CT_KEYRING=/usr/share/keyrings/nvidia-container-toolkit-keyring.gpg
NVIDIA_CT_SOURCE=/etc/apt/sources.list.d/nvidia-container-toolkit.list
NVIDIA_CT_BASE=https://nvidia.github.io/libnvidia-container

module_docker() {
    install_keyring "https://download.docker.com/linux/$DISTRO_ID/gpg" \
        "$DOCKER_KEYRING"

    write_apt_source "$DOCKER_SOURCE" "Types: deb
URIs: https://download.docker.com/linux/$DISTRO_ID
Suites: $DISTRO_CODENAME
Components: stable
Architectures: $DISTRO_ARCH
Signed-By: $DOCKER_KEYRING"

    remove_apt_source /etc/apt/sources.list.d/docker.list
    apt_install "${DOCKER_PACKAGES[@]}"

    add_user_to_group docker

    if nvidia_gpu_present; then
        configure_nvidia_container_runtime
    else
        info "no NVIDIA GPU detected; skipping the nvidia container runtime"
    fi
}

# NVIDIA publishes a legacy .list for this repo (it uses $(ARCH), which apt
# expands). Keep their format so it behaves exactly like the vendor docs.
configure_nvidia_container_runtime() {
    install_keyring "$NVIDIA_CT_BASE/gpgkey" "$NVIDIA_CT_KEYRING" dearmor

    write_apt_source "$NVIDIA_CT_SOURCE" \
        "deb [signed-by=$NVIDIA_CT_KEYRING] $NVIDIA_CT_BASE/stable/deb/\$(ARCH) /"

    apt_install nvidia-container-toolkit

    if [ "$DRY_RUN" = 0 ] && ! have nvidia-ctk; then
        warn "nvidia-ctk is missing; not configuring the docker runtime"
        return 0
    fi

    # Registers the nvidia runtime in /etc/docker/daemon.json (merging with
    # whatever is there) and restarts the daemon.
    run "${SUDO[@]}" nvidia-ctk runtime configure --runtime=docker
    run "${SUDO[@]}" systemctl restart docker
}
