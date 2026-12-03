#!/bin/bash
#
# Created on July 1, 2026
# Updated on December 1, 2026
#
# @author: sgoldsmith
#
# Build and install OpenCV (5.x) from source using SDKMAN Ant/Java and CUDA 13.x on Ubuntu 26.04.
# Uses GCC 14 toolchain to ensure reliable SIMD detection and compiler compatibility.
#
# Steven P. Goldsmith
# sgjava@gmail.com

set -euo pipefail

# --------------------------------------------------
# Logging Helper Functions
# --------------------------------------------------
log_info() {
    echo -e "\e[32m[INFO]\e[0m $1"
}

log_warn() {
    echo -e "\e[33m[WARN]\e[0m $1"
}

log_error() {
    echo -e "\e[31m[ERROR]\e[0m $1"
}

# --------------------------------------------------
# 1. TOOLCHAIN SETUP (Force GCC/G++ 14)
# --------------------------------------------------
log_info "--------------------------------------------------"
log_info "STEP 1: Toolchain Setup & Environment Clean"
log_info "--------------------------------------------------"

if ! command -v gcc-14 &> /dev/null || ! command -v g++-14 &> /dev/null; then
    log_info "Installing gcc-14 and g++-14..."
    sudo apt update
    sudo apt install -y gcc-14 g++-14
fi

unset CFLAGS CXXFLAGS
export CC=/usr/bin/gcc-14
export CXX=/usr/bin/g++-14

log_info "Using CC:  $CC"
log_info "Using CXX: $CXX"

INSTALL_PREFIX="/usr/local"

# Locate CUDA 13.x toolkit path if present
CUDA_PATH=""
if [[ -d "/usr/local/cuda-13.2" ]]; then
    CUDA_PATH="/usr/local/cuda-13.2"
elif [[ -d "/usr/local/cuda-13.3" ]]; then
    CUDA_PATH="/usr/local/cuda-13.3"
elif [[ -d "/usr/local/cuda" ]]; then
    CUDA_PATH="/usr/local/cuda"
else
    CUDA_PATH=$(find /usr/local/ -maxdepth 1 -type d -name "cuda-13*" 2>/dev/null | sort -V | tail -n 1 || true)
fi

if [[ -z "$CUDA_PATH" || ! -d "$CUDA_PATH" ]]; then
    log_error "Compatible CUDA 13.x toolkit not found under /usr/local/."
    exit 1
fi
log_info "Using CUDA_PATH: $CUDA_PATH"

log_info "--------------------------------------------------"
log_info "STEP 2: Purge Old OpenCV Installation Artifacts"
log_info "--------------------------------------------------"
sudo rm -rf "$INSTALL_PREFIX/include/opencv4" "$INSTALL_PREFIX/include/opencv5"
sudo rm -f "$INSTALL_PREFIX/lib/libopencv_"*
sudo rm -rf "$INSTALL_PREFIX/share/opencv4" "$INSTALL_PREFIX/share/opencv5"
sudo rm -rf "$INSTALL_PREFIX/share/java/opencv4" "$INSTALL_PREFIX/share/java/opencv5"

log_info "--------------------------------------------------"
log_info "STEP 3: Install System Dependencies"
log_info "--------------------------------------------------"
sudo apt update
sudo apt install -y \
    build-essential cmake ninja-build pkg-config git \
    libjpeg-dev libpng-dev libtiff-dev libwebp-dev libv4l-dev \
    libopenblas-dev libtbb-dev libprotobuf-dev protobuf-compiler \
    libavcodec-dev libavformat-dev libswscale-dev libavutil-dev

log_info "--------------------------------------------------"
log_info "STEP 4: Clone OpenCV 5.x Source Repositories"
log_info "--------------------------------------------------"
cd "$HOME"
rm -rf opencv opencv_contrib
git clone --depth 1 https://github.com/opencv/opencv.git
git clone --depth 1 https://github.com/opencv/opencv_contrib.git

log_info "--------------------------------------------------"
log_info "STEP 5: Patch VideoIO for FFmpeg 8 Compatibility"
log_info "--------------------------------------------------"
python3 -c '
import pathlib

hw_file = pathlib.Path("opencv/modules/videoio/src/cap_ffmpeg_hw.hpp")
if hw_file.exists():
    content = hw_file.read_text()
    updated = content.replace("c->pix_fmts[i]", "AV_PIX_FMT_NONE").replace("c->pix_fmts", "nullptr")
    if updated != content:
        hw_file.write_text(updated)
        print("Patched cap_ffmpeg_hw.hpp")
    else:
        print("cap_ffmpeg_hw.hpp already compatible or pattern not found")

impl_file = pathlib.Path("opencv/modules/videoio/src/cap_ffmpeg_impl.hpp")
if impl_file.exists():
    content = impl_file.read_text()
    updated = content.replace("codec->supported_framerates", "nullptr")
    if updated != content:
        impl_file.write_text(updated)
        print("Patched cap_ffmpeg_impl.hpp")
    else:
        print("cap_ffmpeg_impl.hpp already compatible or pattern not found")
'

log_info "--------------------------------------------------"
log_info "STEP 6: Resolve SDKMAN Environment Paths"
log_info "--------------------------------------------------"
if [ -f /etc/environment ]; then
    set -a
    # shellcheck disable=SC1091
    source /etc/environment
    set +a
fi

if [ -f "$HOME/.sdkman/bin/sdkman-init.sh" ]; then
    set +u
    # shellcheck disable=SC1091
    source "$HOME/.sdkman/bin/sdkman-init.sh"
    set -u
fi

if [ -z "${JAVA_HOME:-}" ] || [ -z "${ANT_HOME:-}" ]; then
    log_error "JAVA_HOME or ANT_HOME is missing from the environment."
    exit 1
fi

ANT_BIN="$ANT_HOME/bin/ant"
log_info "Using Java Home: $JAVA_HOME"
log_info "Using Ant Executable: $ANT_BIN"

export PATH="${CUDA_PATH}/bin:${PATH}"
export PKG_CONFIG_PATH="/usr/local/lib/pkgconfig:/usr/local/share/pkgconfig:${PKG_CONFIG_PATH:-}"
export LD_LIBRARY_PATH="${CUDA_PATH}/lib64:${LD_LIBRARY_PATH:-}"
export CPATH="${CUDA_PATH}/include:/usr/local/include:${CPATH:-}"

log_info "--------------------------------------------------"
log_info "STEP 7: Configure CMake for Ninja Build (CUDA 13.x / sm_75)"
log_info "--------------------------------------------------"
rm -rf "$HOME/opencv/build"
mkdir -p "$HOME/opencv/build"
cd "$HOME/opencv/build"

cmake -G Ninja \
    -D CMAKE_C_COMPILER=/usr/bin/gcc-14 \
    -D CMAKE_CXX_COMPILER=/usr/bin/g++-14 \
    -D CMAKE_BUILD_TYPE=RELEASE \
    -D CMAKE_INSTALL_PREFIX="$INSTALL_PREFIX" \
    -D OPENCV_EXTRA_MODULES_PATH="$HOME/opencv_contrib/modules" \
    -D WITH_CUDA=ON \
    -D CMAKE_CUDA_ARCHITECTURES=75 \
    -D BUILD_opencv_cudacodec=ON \
    -D WITH_CUDNN=ON \
    -D WITH_CUBLAS=ON \
    -D ENABLE_FAST_MATH=ON \
    -D CUDA_FAST_MATH=ON \
    -D WITH_FFMPEG=ON \
    -D WITH_GSTREAMER=OFF \
    -D BUILD_opencv_python3=OFF \
    -D BUILD_opencv_java=ON \
    -D ANT_EXECUTABLE="$ANT_BIN" \
    -D JAVA_HOME="$JAVA_HOME" \
    -D BUILD_opencv_dnn=ON \
    -D OPENCV_DNN_CUDA=ON \
    -D CMAKE_CXX_STANDARD=17 \
    -D CPU_BASELINE=NONE \
    -D CPU_DISPATCH= \
    -D BUILD_TESTS=OFF \
    -D BUILD_PERF_TESTS=OFF \
    -D BUILD_EXAMPLES=OFF \
    ..

log_info "--------------------------------------------------"
log_info "STEP 8: Compile and Install"
log_info "--------------------------------------------------"
ninja -j"$(nproc)"
sudo ninja install
sudo ldconfig

log_info "--------------------------------------------------"
log_info "STEP 9: Verify Compiled OpenCV 5.x Java Artifacts"
log_info "--------------------------------------------------"
BUILT_JAVA_SO=$(find "$HOME/opencv/build/lib" -maxdepth 1 -name "libopencv_java*.so" ! -type l | head -n 1 || true)

if [ -n "$BUILT_JAVA_SO" ]; then
    SO_NAME=$(basename "$BUILT_JAVA_SO")
    log_info "Built native Java library: $SO_NAME"
    ls -lh "$BUILT_JAVA_SO"
    for dir in "$INSTALL_PREFIX/share/java" "$INSTALL_PREFIX/lib"; do
        if [ -f "$dir/$SO_NAME" ]; then
            ls -lh "$dir/$SO_NAME"
        fi
    done
else
    log_warn "No libopencv_java*.so found in $HOME/opencv/build/lib!"
fi

log_info "--------------------------------------------------"
log_info "OpenCV 5.x CUDA build complete."
log_info "--------------------------------------------------"

