#!/bin/bash
#
# Created on May 24, 2026
# Updated on December 1, 2026
#
# @author: sgoldsmith
#
# Build and install OpenCV (5.x) from source using SDKMAN Ant/Java on Ubuntu 26.04.
# Clones repository source trees directly into $HOME.
#
# Steven P. Goldsmith
# sgjava@gmail.com

set -euo pipefail

# 1. CLEAN ENVIRONMENT
unset CC CXX CFLAGS CXXFLAGS
export CC=/usr/bin/gcc
export CXX=/usr/bin/g++

INSTALL_PREFIX="/usr/local"

echo "--------------------------------------------------"
echo "STEP 1: Purge Old OpenCV Installation Artifacts"
echo "--------------------------------------------------"
echo "Removing old libraries and jars from $INSTALL_PREFIX..."
sudo rm -rf "$INSTALL_PREFIX/include/opencv4" "$INSTALL_PREFIX/include/opencv5"
sudo rm -f "$INSTALL_PREFIX/lib/libopencv_"*
sudo rm -rf "$INSTALL_PREFIX/share/opencv4" "$INSTALL_PREFIX/share/opencv5"
sudo rm -rf "$INSTALL_PREFIX/share/java/opencv4" "$INSTALL_PREFIX/share/java/opencv5"

echo "--------------------------------------------------"
echo "STEP 2: Install System Dependencies"
echo "--------------------------------------------------"
sudo apt-get update
sudo apt-get install -y \
    build-essential cmake ninja-build pkg-config git \
    libjpeg-dev libpng-dev libtiff-dev libwebp-dev libv4l-dev \
    libopenblas-dev libtbb-dev libva-dev libdrm-dev \
    libavcodec-dev libavformat-dev libswscale-dev libavutil-dev

echo "--------------------------------------------------"
echo "STEP 3: Clone OpenCV 5.x Source Repositories"
echo "--------------------------------------------------"
cd "$HOME"
rm -rf opencv opencv_contrib
git clone --depth 1 https://github.com/opencv/opencv.git
git clone --depth 1 https://github.com/opencv/opencv_contrib.git

echo "--------------------------------------------------"
echo "STEP 3.5: Patch VideoIO for FFmpeg 8 Compatibility"
echo "--------------------------------------------------"
python3 -c '
import pathlib

# 1. Fix cap_ffmpeg_hw.hpp (pix_fmts loop)
hw_file = pathlib.Path("opencv/modules/videoio/src/cap_ffmpeg_hw.hpp")
if hw_file.exists():
    content = hw_file.read_text()
    updated = content.replace("c->pix_fmts[i]", "AV_PIX_FMT_NONE").replace("c->pix_fmts", "nullptr")
    if updated != content:
        hw_file.write_text(updated)
        print("Successfully patched cap_ffmpeg_hw.hpp")
    else:
        print("cap_ffmpeg_hw.hpp already compatible or pattern not found")

# 2. Fix cap_ffmpeg_impl.hpp (supported_framerates)
impl_file = pathlib.Path("opencv/modules/videoio/src/cap_ffmpeg_impl.hpp")
if impl_file.exists():
    content = impl_file.read_text()
    updated = content.replace("codec->supported_framerates", "nullptr")
    if updated != content:
        impl_file.write_text(updated)
        print("Successfully patched cap_ffmpeg_impl.hpp")
    else:
        print("cap_ffmpeg_impl.hpp already compatible or pattern not found")
'
echo "Patches processed."

echo "--------------------------------------------------"
echo "STEP 4: Resolve SDKMAN Environment Paths"
echo "--------------------------------------------------"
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
    echo "JAVA_HOME or ANT_HOME is missing from the environment."
    echo "Please ensure you have sourced /etc/environment or restarted your shell."
    exit 1
fi

ANT_BIN="$ANT_HOME/bin/ant"
echo "Using Java Home: $JAVA_HOME"
echo "Using Ant Executable: $ANT_BIN"

echo "--------------------------------------------------"
echo "STEP 5: Configure and Build"
echo "--------------------------------------------------"
rm -rf "$HOME/opencv/build"
mkdir -p "$HOME/opencv/build"
cd "$HOME/opencv/build"

cmake -G Ninja \
    -D CMAKE_BUILD_TYPE=RELEASE \
    -D CMAKE_INSTALL_PREFIX="$INSTALL_PREFIX" \
    -D OPENCV_EXTRA_MODULES_PATH="$HOME/opencv_contrib/modules" \
    -D OPENCV_SKIP_COMPILER_CHECKS=ON \
    -D WITH_FFMPEG=ON \
    -D WITH_GSTREAMER=OFF \
    -D WITH_VAAPI=ON \
    -D BUILD_opencv_python3=OFF \
    -D BUILD_opencv_java=ON \
    -D ANT_EXECUTABLE="$ANT_BIN" \
    -D JAVA_HOME="$JAVA_HOME" \
    -D CMAKE_CXX_STANDARD=17 \
    -D BUILD_TESTS=OFF \
    -D BUILD_PERF_TESTS=OFF \
    -D BUILD_EXAMPLES=OFF \
    ..

echo "--------------------------------------------------"
echo "STEP 6: Compile and Install"
echo "--------------------------------------------------"
ninja -j"$(nproc)"
sudo ninja install
sudo ldconfig

echo "--------------------------------------------------"
echo "STEP 7: Verify Compiled OpenCV 5.x Java Artifacts"
echo "--------------------------------------------------"
BUILT_JAVA_SO=$(find "$HOME/opencv/build/lib" -maxdepth 1 -name "libopencv_java*.so" ! -type l | head -n 1 || true)

if [ -n "$BUILT_JAVA_SO" ]; then
    SO_NAME=$(basename "$BUILT_JAVA_SO")
    echo "Found compiled Java library: $SO_NAME"
    ls -lh "$BUILT_JAVA_SO"
    for dir in "$INSTALL_PREFIX/share/java" "$INSTALL_PREFIX/lib"; do
        if [ -f "$dir/$SO_NAME" ]; then
            ls -lh "$dir/$SO_NAME"
        fi
    done
else
    echo "WARNING: No libopencv_java*.so found in build directory!"
fi

echo "--------------------------------------------------"
echo "OpenCV 5.x build complete."
echo "--------------------------------------------------"

