#!/bin/bash
set -e

cd "$(dirname "$0")"

DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

# Find the SDK
SDK_PATH=""
for candidate in \
    "$DEVELOPER_DIR/Platforms/MacOSX.platform/Developer/SDKs/MacOSX27.2.sdk" \
    "$DEVELOPER_DIR/Platforms/MacOSX.platform/Developer/SDKs/MacOSX27.sdk" \
    "$DEVELOPER_DIR/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"; do
    if [ -d "$candidate" ]; then
        SDK_PATH="$candidate"
        break
    fi
done

if [ -z "$SDK_PATH" ]; then
    echo "ERROR: No MacOSX SDK found"
    exit 1
fi

# Find clang via xcrun using the full Xcode developer dir
CLANG="$(DEVELOPER_DIR="$DEVELOPER_DIR" xcrun -find clang 2>/dev/null)"

# XCTest framework location (macOS dev version)
XCTEST_FW="$DEVELOPER_DIR/Platforms/MacOSX.platform/Developer/Library/Frameworks"

echo "clang:   $CLANG"
echo "SDK:     $SDK_PATH"
echo "XCTest:  $XCTEST_FW"
echo ""

echo "=== Compiling RedPill3 Test Suite ==="

SRC_FILES=(
    # Original source files (need to compile for tests to link)
    GLUtils.m
    MatrixStrip.m
    MatrixTexture.m
    MatrixPrefsWindow.m
    MatrixView.m
    MetalAbstraction.m
    MetalRenderEngine.m
    MetalGlyphTexture.m
    MatrixMetalView.m
    # Test files
    MatrixStripTests.m
    MatrixStrip+Tests.m
    MatrixTextureTests.m
    MatrixTexture+Tests.m
    MatrixPrefsWindow+Tests.m
    MatrixViewTests.m
    MatrixPrefsWindowTests.m
    MatrixMacrosTests.m
    GLUtilsTests.m
    MetalAbstractionTests.m
    MetalRenderEngineTests.m
    MetalGlyphTextureTests.m
    MatrixMetalViewTests.m
    XCTestStub.m
    main.m
)

CFLAGS=(
    -arch arm64
    -arch x86_64
    -isysroot "$SDK_PATH"
    -I "$PWD"
    -F "$XCTEST_FW"
    -F "$SDK_PATH/System/Library/Frameworks"
    -F "$SDK_PATH/System/Library/PrivateFrameworks"
    -fobjc-arc
    -fmodules
    -O0
    -g
    -Wall
    # Make __private_extern__ symbols visible for testing
)

# Override __private_extern__ for GLUtils to export symbols
GLFLAGS=("${CFLAGS[@]}" -U__private_extern__ -D__private_extern__=)

# Compile each file into .o
echo "Compiling sources..."
OBJ_FILES=()
for src in "${SRC_FILES[@]}"; do
    echo "  → $src"
    # Use GLFLAGS for GLUtils.m to export symbols, CFLAGS for everything else
    if [[ "$src" == "GLUtils.m" ]]; then
        if ! "$CLANG" -c "${GLFLAGS[@]}" "$src" -o "${src%.m}.o" 2>&1; then
            echo "FAIL: Could not compile $src"
            exit 1
        fi
    else
        if ! "$CLANG" -c "${CFLAGS[@]}" "$src" -o "${src%.m}.o" 2>&1; then
            echo "FAIL: Could not compile $src"
            exit 1
        fi
    fi
    OBJ_FILES+=("${src%.m}.o")
done

echo ""
echo "Linking test executable..."

LINK_ARGS=()
# OpenGL is gone from the sources and the link list: no source or test calls
# GL functions anymore.  GLKit stays linked for matrix math only.
for fw in Foundation AppKit ScreenSaver Metal MetalKit GLKit Accelerate Cocoa; do
    LINK_ARGS+=("-framework" "$fw")
done

if ! "$CLANG" "${CFLAGS[@]}" \
    -U__private_extern__ -D__private_extern__= \
    "${OBJ_FILES[@]}" "${LINK_ARGS[@]}" -o RedPillTests 2>&1; then
    echo "FAIL: Linking failed"
    rm -f "${OBJ_FILES[@]}"
    exit 1
fi

echo "Binary: $(file RedPillTests)"
echo ""
echo "=== Running Tests ==="
echo "---"
# Under `set -e` a bare failing run terminates the script right
# here, skipping the results summary and the .o cleanup below.  The `||` puts
# the run in a conditional context so set -e stays out of the way.
exit_code=0
./RedPillTests 2>&1 || exit_code=$?
echo "---"
echo ""
echo "=== Results ==="
if [ $exit_code -eq 0 ]; then
    echo "ALL TESTS PASSED"
else
    echo "SOME TESTS FAILED (exit code: $exit_code)"
fi

# Cleanup object files
rm -f "${OBJ_FILES[@]}"

exit $exit_code
