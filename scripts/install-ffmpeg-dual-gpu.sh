#!/bin/bash
#
# Created on July 1, 2026
# Updated on December 1, 2026
#
# @author: sgoldsmith
#
# Compiles an optimized, full-featured FFmpeg binary featuring hardware acceleration for
# NVIDIA CUDA/NVDEC and Intel Quick Sync Video (QSV / VAAPI / libvpl) on Ubuntu 26.04.
#
# Steven P. Goldsmith
# sgjava@gmail.com

set -euo pipefail

# --- Color Constants ---
readonly RED='\033[0;31m'
readonly GREEN='\033[0;32m'
readonly YELLOW='\033[0;33m'
readonly NC='\033[0;0m'

log_info() { echo -e "${GREEN}[INFO]${NC} $1"; }
log_warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1"; }

readonly NV_CODEC_HEADERS_TAG="${NV_CODEC_HEADERS_TAG:-n13.0.19.0}"

# --- Pre-flight Checks ---
if [[ $EUID -ne 0 ]]; then
    log_error "This script must be run as root. Use: sudo ./install-ffmpeg-dual-gpu.sh"
    exit 1
fi

if [[ -n "${SUDO_USER:-}" ]]; then
    readonly REAL_USER="${SUDO_USER}"
else
    readonly REAL_USER="${USER}"
fi

# 1. Locate Driver-Compatible CUDA Toolkit Path
log_info "Locating driver-compatible CUDA toolkit environment..."
if [[ -d "/usr/local/cuda" ]]; then
    readonly CUDA_PATH="/usr/local/cuda"
elif [[ -d "/usr/local/cuda-13.2" ]]; then
    readonly CUDA_PATH="/usr/local/cuda-13.2"
elif [[ -d "/usr/local/cuda-13.3" ]]; then
    readonly CUDA_PATH="/usr/local/cuda-13.3"
else
    readonly CUDA_PATH=$(find /usr/local/ -maxdepth 1 -type d -name "cuda-13*" 2>/dev/null | sort -V | tail -n 1 || true)
fi

if [[ -z "${CUDA_PATH}" || ! -d "${CUDA_PATH}" ]]; then
    log_error "CUDA toolkit path could not be resolved under /usr/local. Please verify your install stack."
    exit 1
fi
log_info "Targeting CUDA home path: ${CUDA_PATH}"

# 2. Update System Index and Install Codec Dependencies
log_info "Updating package metadata and synchronizing dual-GPU codec libraries..."
add-apt-repository -y universe
apt-get update
apt-get install -y \
    build-essential \
    pkg-config \
    git \
    yasm \
    nasm \
    libpci-dev \
    libnuma-dev \
    libx264-dev \
    libx265-dev \
    libvpx-dev \
    libmp3lame-dev \
    libopus-dev \
    libva-dev \
    libdrm-dev \
    libvpl-dev \
    libvpl-tools \
    libmfx-gen1.2 \
    intel-media-va-driver-non-free \
    va-driver-all \
    vainfo

# 3. Secure User Group Access & Default iHD VAAPI Driver Env
log_info "Ensuring user '${REAL_USER}' is mapped to hardware rendering groups..."
usermod -aG render,video "${REAL_USER}"

readonly PROFILE_SCRIPT="/etc/profile.d/intel-media.sh"
cat << 'EOF' > "${PROFILE_SCRIPT}"
export LIBVA_DRIVER_NAME=iHD
EOF
chmod +x "${PROFILE_SCRIPT}"

# 4. Establish Temporary Compilation Workspace Area
readonly WORK_DIR="/tmp/ffmpeg_dual_gpu_build"
log_info "Initializing volatile build workspace directory: ${WORK_DIR}"
rm -rf "${WORK_DIR}"
mkdir -p "${WORK_DIR}"
cd "${WORK_DIR}"

# 5. Pull and Inject Pinned NVIDIA Codec Headers
log_info "Cloning and checking out NVIDIA Codec Headers (${NV_CODEC_HEADERS_TAG})..."
git clone --depth 1 https://git.videolan.org/git/ffmpeg/nv-codec-headers.git
cd nv-codec-headers
git checkout "${NV_CODEC_HEADERS_TAG}"
make -j"$(nproc)"
make install PREFIX=/usr/local
cd "${WORK_DIR}"

# 6. Clone FFmpeg Source
log_info "Retrieving fresh FFmpeg source..."
git clone --depth 1 https://github.com/FFmpeg/FFmpeg.git ffmpeg-source
cd ffmpeg-source

# 7. Export Environment Toolchain Variables
export PATH="${CUDA_PATH}/bin:${PATH}"
export PKG_CONFIG_PATH="/usr/local/lib/pkgconfig:/usr/local/share/pkgconfig:${PKG_CONFIG_PATH:-}"
export LD_LIBRARY_PATH="${CUDA_PATH}/lib64:${LD_LIBRARY_PATH:-}"
export CPATH="${CUDA_PATH}/include:/usr/local/include:${CPATH:-}"

# 8. Configure Multi-GPU Build
log_info "Configuring compilation matrix with cross-GPU architecture flags..."
./configure \
  --prefix=/usr/local \
  --enable-shared \
  --disable-static \
  --enable-gpl \
  --enable-nonfree \
  --enable-libx264 \
  --enable-libx265 \
  --enable-libvpx \
  --enable-libmp3lame \
  --enable-libopus \
  --enable-cuda-nvcc \
  --nvccflags="-arch=sm_75" \
  --enable-vaapi \
  --enable-libvpl \
  --extra-cflags="-I${CUDA_PATH}/include -I/usr/local/include -O3" \
  --extra-ldflags="-L${CUDA_PATH}/lib64 -L/usr/local/lib"

# 9. Compile and Install
log_info "Compiling with $(nproc) cores..."
make -j"$(nproc)"
make install

# 10. Refresh Dynamic Linker Cache
log_info "Refreshing dynamic runtime bindings cache..."
echo "/usr/local/lib" > /etc/ld.so.conf.d/ffmpeg-dual-gpu.conf
ldconfig

# --- Post-Install Cleanup ---
rm -rf "${WORK_DIR}"

log_info "=========================================================================="
log_info " Dual-GPU Hybrid FFmpeg Suite Installation Finished!                      "
log_info "=========================================================================="
log_info "Binary location verified: $(command -v ffmpeg)"
log_info "Active Version Verification: $(ffmpeg -version | head -n 1)"
log_info "NOTE: Use VAAPI/QSV on Intel iGPU for encoding; apply group/env changes with:"
echo -e "${YELLOW}newgrp render && newgrp video && source /etc/profile.d/intel-media.sh${NC}"

