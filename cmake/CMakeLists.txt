cmake_minimum_required(VERSION 3.22.1)

# Standalone build of the engine-independent half of the omp-cef Android client.
#
# This target exists so the protocol / crypto / transport / resource code can be
# compiled and unit-tested WITHOUT pulling in an open.mp or SA-MP client. The
# game-facing files (CefBrowser, CefSession) are intentionally excluded: they
# include host headers such as ../Client.h and RenderWare/rw.h.
#
# Cross-compile for Android with the NDK toolchain file, e.g.:
#
#   cmake -S . -B build-core \
#     -DCMAKE_TOOLCHAIN_FILE="$ANDROID_NDK/build/cmake/android.toolchain.cmake" \
#     -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-24
#   cmake --build build-core -j
#
# It also builds on a Linux host (needs zlib headers) since the only
# Android-specific dependency is <android/log.h>.

project(omp_cef_core LANGUAGES C CXX)

set(CEF_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../native/Cef")

add_library(cef_core STATIC
        "${CEF_DIR}/CefProtocol.cpp"
        "${CEF_DIR}/CefCrypto.cpp"
        "${CEF_DIR}/CefJson.cpp"
        "${CEF_DIR}/CefPak.cpp"
        "${CEF_DIR}/CefNetwork.cpp"
        "${CEF_DIR}/CefResources.cpp"
        "${CEF_DIR}/thirdparty/aes.c"
        "${CEF_DIR}/thirdparty/blake2b-ref.c"
        "${CEF_DIR}/thirdparty/ikcp.c"
        "${CEF_DIR}/thirdparty/tweetnacl.c"
)

target_include_directories(cef_core PUBLIC
        "${CEF_DIR}"
        "${CEF_DIR}/thirdparty"
)

target_compile_features(cef_core PRIVATE cxx_std_20)

# -w on the vendored C sources: they are imported verbatim and are not ours to
# clean up. Project code keeps warnings on.
set_source_files_properties(
        "${CEF_DIR}/thirdparty/aes.c"
        "${CEF_DIR}/thirdparty/blake2b-ref.c"
        "${CEF_DIR}/thirdparty/ikcp.c"
        "${CEF_DIR}/thirdparty/tweetnacl.c"
        PROPERTIES COMPILE_OPTIONS "-w"
)

find_library(ANDROID_LOG_LIB log)
if (ANDROID_LOG_LIB)
    target_link_libraries(cef_core PUBLIC ${ANDROID_LOG_LIB})
endif()

find_package(ZLIB REQUIRED)
target_link_libraries(cef_core PUBLIC ZLIB::ZLIB)

find_package(Threads REQUIRED)
target_link_libraries(cef_core PUBLIC Threads::Threads)
