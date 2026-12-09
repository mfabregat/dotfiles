#!/usr/bin/env bash
#
# Module: nvidia
# Optional: only runs when an NVIDIA GPU is present (lspci) and no working
# driver is installed yet. Uses NVIDIA's CUDA apt repository (the official apt
# path for Debian/Ubuntu) and their pinning package so the branch stays on
# 595 instead of drifting to a newer feature branch.
#
# Secure Boot: the DKMS module must be signed, which needs a MOK enrollment on
# the next reboot. That part stays manual and is listed in the final checklist.

NVIDIA_BRANCH=595
NVIDIA_PIN_PACKAGE=nvidia-driver-pinning-$NVIDIA_BRANCH

# Suspend/hibernate tuning used on this machine: preserve VRAM across suspend
# and keep the driver's temporary files off a small /tmp. Written only when
# the file does not exist, so local edits win.
NVIDIA_MODPROBE_FILE=/etc/modprobe.d/nvidia-open.conf
NVIDIA_MODPROBE_OPTIONS="options nvidia NVreg_PreserveVideoMemoryAllocations=2
options nvidia NVreg_EnableS0ixPowerManagement=1
options nvidia NVreg_TemporaryFilePath=/var/tmp/
options nvidia NVreg_UseKernelSuspendNotifiers=1"

module_nvidia() {
    if ! nvidia_gpu_present; then
        info "no NVIDIA GPU detected; skipping the driver"
        return 0
    fi

    if have nvidia-smi && nvidia-smi >/dev/null 2>&1; then
        info "NVIDIA driver already working: $(driver_version)"
        install_modprobe_options
        return 0
    fi

    setup_cuda_repo
    apt_install "$(kernel_headers_package)" dkms

    # The pinning package has to be installed before the driver, otherwise apt
    # is free to pick another branch.
    apt_install "$NVIDIA_PIN_PACKAGE"
    apt_install nvidia-open

    log "updating the initramfs"
    run "${SUDO[@]}" update-initramfs -u

    install_modprobe_options
    info "reboot required to load the NVIDIA modules"
}

driver_version() {
    nvidia-smi --query-gpu=driver_version --format=csv,noheader 2>/dev/null | head -n1
}

setup_cuda_repo() {
    local repo url tmp
    if [ -s /usr/share/keyrings/cuda-archive-keyring.gpg ]; then
        info "CUDA keyring already present"
        return 0
    fi

    repo=$(cuda_repo_name)
    url="https://developer.download.nvidia.com/compute/cuda/repos/$repo/$DISTRO_ARCH/cuda-keyring_1.1-1_all.deb"
    log "adding the NVIDIA CUDA repository ($repo)"

    if [ "$DRY_RUN" = 1 ]; then
        info "would install $url"
        return 0
    fi

    tmp=$(work_dir nvidia)
    curl -fsSL -o "$tmp/cuda-keyring.deb" "$url" || die "could not download $url"
    "${SUDO[@]}" dpkg -i "$tmp/cuda-keyring.deb"
    apt_invalidate
}

install_modprobe_options() {
    if [ -f "$NVIDIA_MODPROBE_FILE" ]; then
        info "modprobe options already present: $NVIDIA_MODPROBE_FILE"
        return 0
    fi
    write_system_file "$NVIDIA_MODPROBE_FILE" "$NVIDIA_MODPROBE_OPTIONS"
}
