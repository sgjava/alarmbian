#!/bin/bash
#
# Created on May 24, 2026
# Updated on December 2, 2026
#
# @author: sgoldsmith
#
# Build and install FFmpeg from source with shared libraries (.so),
# hardware acceleration auto-detection, and free/non-free codecs on Ubuntu 26.04.
# Clones repository source trees directly into $HOME.
#
# Steven P. Goldsmith
# sgjava@gmail.com

set -euo pipefail

WORKSPACE="$HOME/ffmpeg_shared_build"
INSTALL_PREFIX="/usr/local"
NV_CODEC_HEADERS_TAG="${NV_CODEC_HEADERS_TAG:-n13.0.19.0}"

# Arrays to programmatically accumulate build flags and dependencies
CONF_FLAGS=()
DEPS=(
    build-essential git pkg-config nasm yasm libsdl2-dev
    libx264-dev libx265-dev libvpx-dev libmp3lame-dev
    libopus-dev libfdk-aac-dev libaom-dev libnuma-dev libv4l-dev
    libssl-dev libvpl-tools dkms "linux-headers-$(uname -r)"
)

echo "--------------------------------------------------"
echo "STEP 1: Hardware Acceleration Auto-Detection"
echo "--------------------------------------------------"

# 1. Test for NVIDIA CUDA Pipeline and active kernel module/device nodes
if command -v nvidia-smi &> /dev/null || [ -d /usr/local/cuda ] || [ -c /dev/nvidiactl ]; then
    echo "[DETECTED] NVIDIA hardware/drivers. Preparing NVENC/NVDEC/CUDA runtime infrastructure..."
    DETECT_CUDA=true
else
    DETECT_CUDA=false
fi

# 2. Test for Intel/AMD Open Source VAAPI Pipeline (excluding virtual GPUs)
if [ -d /sys/module/i915 ] || [ -d /sys/module/xe ] || [ -d /sys/module/amdgpu ]; then
    echo "[DETECTED] Intel or AMD DRM subsystems. Enabling VAAPI infrastructure..."
    DETECT_VAAPI=true
elif [ -c /dev/dri/renderD128 ] && ! grep -qE "vmwgfx|virtio_gpu|qxl|bochs" /proc/modules; then
    echo "[DETECTED] Physical DRM render node. Enabling VAAPI infrastructure..."
    DETECT_VAAPI=true
else
    echo "[INFO] Virtualized or non-VAAPI display adapter detected. Skipping VAAPI."
    DETECT_VAAPI=false
fi

# 3. Test for AMD Advanced Media Framework (AMF) Header Eligibility
if [ -d /sys/module/amdgpu ]; then
    echo "[DETECTED] AMD Radeon Graphics. Preparing AMF compilation headers..."
    DETECT_AMF=true
else
    DETECT_AMF=false
fi

echo "--------------------------------------------------"
echo "STEP 2: Resolve and Pull Prerequisites via APT"
echo "--------------------------------------------------"
if [ "$DETECT_VAAPI" = true ]; then
    sudo add-apt-repository -y universe
    DEPS+=(
        libva-dev libdrm-dev libvpl-dev libmfx-gen1.2
        intel-media-va-driver-non-free va-driver-all vainfo
    )
fi

sudo apt update
sudo apt install -y "${DEPS[@]}"

# Ensure DKMS modules are built and loaded for the running kernel on NVIDIA setups
if [ "$DETECT_CUDA" = true ]; then
    if command -v dkms &> /dev/null && ls /usr/src/nvidia* &> /dev/null 2>&1; then
        sudo dkms autoinstall -k "$(uname -r)" || true
    fi
    if ! lsmod | grep -qE "^nvidia\b"; then
        sudo modprobe nvidia nvidia-uvm nvidia-modeset || true
    fi
fi

# Setup or reset a completely pristine workspace for multi-run safety
if [ -d "$WORKSPACE" ]; then
    echo "Existing build workspace detected. Purging old trees for multi-run safety..."
    rm -rf "$WORKSPACE"
fi
mkdir -p "$WORKSPACE"
cd "$WORKSPACE"

echo "--------------------------------------------------"
echo "STEP 3: Process External Vendor Headers"
echo "--------------------------------------------------"

# If CUDA is active, clone and pin the required NV-Codec definitions
if [ "$DETECT_CUDA" = true ]; then
    echo "Cloning NVENC/NVDEC definitions (${NV_CODEC_HEADERS_TAG})..."
    git clone --depth 1 https://git.videolan.org/git/ffmpeg/nv-codec-headers.git
    cd nv-codec-headers
    git checkout "${NV_CODEC_HEADERS_TAG}"
    sudo make install PREFIX="$INSTALL_PREFIX"
    cd "$WORKSPACE"
fi

# If AMF is active, install the open-source AMD AMF headers into system paths
if [ "$DETECT_AMF" = true ]; then
    echo "Cloning AMD Advanced Media Framework headers..."
    git clone --depth 1 https://github.com/GPUOpen-LibrariesAndSDKs/AMF.git
    sudo rm -rf /usr/local/include/AMF
    sudo mkdir -p /usr/local/include/AMF
    sudo cp -r AMF/amf/public/include/* /usr/local/include/AMF/
fi

echo "--------------------------------------------------"
echo "STEP 4: Clone Stable Production FFmpeg Source"
echo "--------------------------------------------------"
git clone --depth 1 https://github.com/FFmpeg/FFmpeg.git ffmpeg_src
cd ffmpeg_src

echo "--------------------------------------------------"
echo "STEP 5: Dynamically Assemble Compilation Engine Flags"
echo "--------------------------------------------------"

# Core global flags for shared OpenCV linkages
# Replaced --enable-v4l2 with --enable-indev=v4l2 and --enable-outdev=v4l2
CONF_FLAGS+=(
    --prefix="$INSTALL_PREFIX"
    --enable-gpl
    --enable-nonfree
    --enable-shared
    --disable-static
    --enable-pic
    --enable-network
    --enable-openssl
    --enable-indev=v4l2
    --enable-outdev=v4l2
    --extra-cflags='-I/usr/local/include -O3'
    --extra-ldflags='-L/usr/local/lib'
)

# Standard Software Codec Blocks
CONF_FLAGS+=(
    --enable-libx264
    --enable-libx265
    --enable-libvpx
    --enable-libmp3lame
    --enable-libopus
    --enable-libfdk-aac
    --enable-libaom
)

# Append detected hardware pipelines
if [ "$DETECT_CUDA" = true ]; then
    CONF_FLAGS+=(
        --enable-cuda-nvcc
        --enable-libnpp
        --enable-ffnvcodec
        --enable-nvenc
        --enable-nvdec
    )
fi

if [ "$DETECT_VAAPI" = true ]; then
    CONF_FLAGS+=(--enable-vaapi --enable-libvpl)
    sudo usermod -aG render,video "${SUDO_USER:-$USER}"
    if [ -d /sys/module/i915 ] || [ -d /sys/module/xe ]; then
        echo 'export LIBVA_DRIVER_NAME=iHD' | sudo tee /etc/profile.d/intel-media.sh >/dev/null
    fi
fi

if [ "$DETECT_AMF" = true ]; then
    CONF_FLAGS+=(--enable-amf)
fi

echo "Configuring FFmpeg with these parameters:"
echo "${CONF_FLAGS[@]}"
echo "--------------------------------------------------"

./configure "${CONF_FLAGS[@]}"

echo "--------------------------------------------------"
echo "STEP 6: Compile, System Install, and Shared Library Bind"
echo "--------------------------------------------------"
make -j"$(nproc)"
sudo make install
sudo ldconfig

echo "--------------------------------------------------"
echo "STEP 7: Post-Installation Validation"
echo "--------------------------------------------------"
echo "Verifying standalone application deployment:"
ls -l "$INSTALL_PREFIX/bin/ffmpeg"
ls -l "$INSTALL_PREFIX/bin/ffplay"
ls -l "$INSTALL_PREFIX/bin/ffprobe"
echo "--------------------------------------------------"
echo "Available hardware acceleration mechanisms built:"
"$INSTALL_PREFIX/bin/ffmpeg" -hwaccels
echo "--------------------------------------------------"
if [ "$DETECT_VAAPI" = true ] && [ -c /dev/dri/renderD128 ]; then
    echo "Running Intel/AMD VAAPI smoke test..."
    if [ -d /sys/module/i915 ] || [ -d /sys/module/xe ]; then
        LIBVA_DRIVER_NAME=iHD "$INSTALL_PREFIX/bin/ffmpeg" -hide_banner -loglevel error \
            -vaapi_device /dev/dri/renderD128 \
            -f lavfi -i testsrc2=duration=1:size=1280x720:rate=30 \
            -vf 'format=nv12,hwupload' -c:v h264_vaapi -qp 23 -f null -
    else
        "$INSTALL_PREFIX/bin/ffmpeg" -hide_banner -loglevel error \
            -vaapi_device /dev/dri/renderD128 \
            -f lavfi -i testsrc2=duration=1:size=1280x720:rate=30 \
            -vf 'format=nv12,hwupload' -c:v h264_vaapi -qp 23 -f null -
    fi
    echo "VAAPI h264_vaapi smoke test passed."
else
    echo "Running software libx264 smoke test..."
    "$INSTALL_PREFIX/bin/ffmpeg" -hide_banner -loglevel error \
        -f lavfi -i testsrc2=duration=1:size=1280x720:rate=30 \
        -c:v libx264 -crf 23 -f null -
    echo "Software libx264 smoke test passed."
fi
echo "--------------------------------------------------"
