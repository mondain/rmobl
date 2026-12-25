cmake_minimum_required(VERSION 3.22)
project(rmobl_native LANGUAGES C)

include(CTest)
include(FetchContent)

if(POLICY CMP0135)
    cmake_policy(SET CMP0135 NEW)
endif()

option(RMOBL_BUILD_OPUS "Build the RMobl voice codec" ON)
# Only radio voice uses Codec2, and the web has no radio.
if(EMSCRIPTEN)
    set(rmobl_codec2_default OFF)
else()
    set(rmobl_codec2_default ON)
endif()
option(RMOBL_BUILD_CODEC2 "Build the low rate radio voice codec" ${rmobl_codec2_default})

# The mobile bridge needs the protocol core. Platform code will supply I/O.
set(BUILD_SHARED_LIBS OFF)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
set(CMAKE_C_VISIBILITY_PRESET hidden)
set(RNC_CRYPTO portable CACHE STRING "" FORCE)
set(RNC_BUILD_HOST OFF CACHE BOOL "" FORCE)
set(RNC_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
# Peers compress what they send with BZip2, so it is built in on every platform.
set(RNC_COMPRESSION ON CACHE BOOL "" FORCE)

FetchContent_Declare(bzip2
    URL https://sourceware.org/pub/bzip2/bzip2-1.0.8.tar.gz
    URL_HASH SHA256=ab5a03176ee106d3f0fa90e381da478ddae405918153cca248e682cd0c4a2269
)
# It has no CMake build of its own.
FetchContent_GetProperties(bzip2)
if(NOT bzip2_POPULATED)
    FetchContent_Populate(bzip2)
endif()
add_library(rmobl_bz2 STATIC
    "${bzip2_SOURCE_DIR}/blocksort.c" "${bzip2_SOURCE_DIR}/huffman.c"
    "${bzip2_SOURCE_DIR}/crctable.c" "${bzip2_SOURCE_DIR}/randtable.c"
    "${bzip2_SOURCE_DIR}/compress.c" "${bzip2_SOURCE_DIR}/decompress.c"
    "${bzip2_SOURCE_DIR}/bzlib.c")
target_include_directories(rmobl_bz2 PUBLIC "$<BUILD_INTERFACE:${bzip2_SOURCE_DIR}>")
# Reticulum-C writes an export of itself, which must name what it links.
install(TARGETS rmobl_bz2 EXPORT reticulum_cTargets ARCHIVE DESTINATION lib)
# Reticulum-C looks for an installed BZip2; point it at this one.
add_library(BZip2::BZip2 ALIAS rmobl_bz2)
set(BZIP2_INCLUDE_DIR "${bzip2_SOURCE_DIR}" CACHE PATH "" FORCE)
set(BZIP2_LIBRARIES BZip2::BZip2)

FetchContent_Declare(reticulum_c
    GIT_REPOSITORY https://github.com/mondain/reticulum-c.git
    GIT_TAG 6216eaabba8a27d8378efd2ec6da7e68eda606c5 # v0.10.0
)
# Build RMobl smoke tests without compiling dependency test suites.
set(rmobl_build_testing "${BUILD_TESTING}")
set(BUILD_TESTING OFF)
FetchContent_MakeAvailable(reticulum_c)
if(RMOBL_BUILD_OPUS)
    if(EMSCRIPTEN)
        # Use the portable C path when the toolchain reports host CPU features.
        set(OPUS_DISABLE_INTRINSICS ON)
        # Older Emscripten sysroots accept the compiler flag but lack its runtime.
        if(CMAKE_C_COMPILER_VERSION VERSION_LESS 16)
            set(OPUS_STACK_PROTECTOR OFF)
        endif()
    endif()
    FetchContent_Declare(opus
        URL https://downloads.xiph.org/releases/opus/opus-1.6.1.tar.gz
        URL_HASH SHA256=6ffcb593207be92584df15b32466ed64bbec99109f007c82205f0194572411a1
    )
    FetchContent_MakeAvailable(opus)
endif()
if(RMOBL_BUILD_CODEC2)
    FetchContent_Declare(codec2
        GIT_REPOSITORY https://github.com/drowe67/codec2.git
        GIT_TAG 06d4c11e699b0351765f10398abb4f663a984f36 # 1.2.0
    )
    # Only what is linked is built: not its programs and demos.
    FetchContent_GetProperties(codec2)
    if(NOT codec2_POPULATED)
        FetchContent_Populate(codec2)
        add_subdirectory(${codec2_SOURCE_DIR} ${codec2_BINARY_DIR} EXCLUDE_FROM_ALL)
    endif()
endif()
set(BUILD_TESTING "${rmobl_build_testing}")

# Android and Linux load the libraries from their packages; iOS and the tests
# link them in. linux/CMakeLists.txt sets RMOBL_SHARED.
if(ANDROID OR RMOBL_SHARED)
    set(rmobl_library_type SHARED)
else()
    set(rmobl_library_type STATIC)
endif()

add_library(rmobl_reticulum ${rmobl_library_type} reticulum_bridge.c node_bridge.c)
target_compile_features(rmobl_reticulum PRIVATE c_std_11)
target_include_directories(rmobl_reticulum PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}")
target_link_libraries(rmobl_reticulum PRIVATE reticulum_c::reticulum_c)

# Stream framing for the TCP transport.
target_sources(rmobl_reticulum PRIVATE hdlc_bridge.c)
if(BUILD_TESTING AND NOT CMAKE_CROSSCOMPILING)
    add_executable(hdlc_smoke hdlc_smoke.c)
    target_link_libraries(hdlc_smoke PRIVATE rmobl_reticulum)
    add_test(NAME hdlc_smoke COMMAND hdlc_smoke)
endif()

# Push-to-talk links and private messages for the app.
target_sources(rmobl_reticulum PRIVATE ptt_bridge.c message_bridge.c)
if(BUILD_TESTING AND NOT CMAKE_CROSSCOMPILING)
    add_executable(ptt_smoke ptt_smoke.c)
    target_link_libraries(ptt_smoke PRIVATE rmobl_reticulum reticulum_c::reticulum_c)
    add_test(NAME ptt_smoke COMMAND ptt_smoke)

    add_executable(message_smoke message_smoke.c)
    target_link_libraries(message_smoke PRIVATE rmobl_reticulum reticulum_c::reticulum_c)
    add_test(NAME message_smoke COMMAND message_smoke)
endif()

if(BUILD_TESTING AND NOT CMAKE_CROSSCOMPILING)
    add_executable(reticulum_smoke reticulum_smoke.c)
    target_link_libraries(reticulum_smoke PRIVATE rmobl_reticulum)
    add_test(NAME reticulum_smoke COMMAND reticulum_smoke)

    add_executable(node_smoke node_smoke.c)
    target_link_libraries(node_smoke PRIVATE rmobl_reticulum)
    add_test(NAME node_smoke COMMAND node_smoke)
endif()

if(EMSCRIPTEN)
    # The module the web app loads. tool/build_web_native.sh installs it.
    add_executable(rmobl_web node_bridge.c)
    target_link_libraries(rmobl_web PRIVATE reticulum_c::reticulum_c)
    set_target_properties(rmobl_web PROPERTIES OUTPUT_NAME rmobl_reticulum_web)
    target_link_options(rmobl_web PRIVATE --no-entry
        "-sMODULARIZE=1" "-sEXPORT_NAME=createRmoblReticulum" "-sENVIRONMENT=web,node"
        "-sEXPORTED_FUNCTIONS=_rmobl_node_start,_rmobl_node_destination,_rmobl_node_announce,_rmobl_node_read_announce,_malloc,_free")
    if(BUILD_TESTING)
        add_test(NAME web_module_smoke COMMAND ${CMAKE_CROSSCOMPILING_EMULATOR}
            "${CMAKE_CURRENT_SOURCE_DIR}/web_module_smoke.js" "$<TARGET_FILE:rmobl_web>")
    endif()
endif()

if(RMOBL_BUILD_OPUS)
    add_library(rmobl_opus ${rmobl_library_type} opus_codec.c)
    target_compile_features(rmobl_opus PRIVATE c_std_11)
    target_include_directories(rmobl_opus PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}")
    target_link_libraries(rmobl_opus PRIVATE Opus::opus)
    if(ANDROID OR RMOBL_SHARED)
        # Export only the rmobl_ API so the bundled libopus cannot clash with another copy.
        target_link_options(rmobl_opus PRIVATE "-Wl,--exclude-libs,ALL")
    endif()

    if(BUILD_TESTING AND (NOT CMAKE_CROSSCOMPILING OR CMAKE_CROSSCOMPILING_EMULATOR))
        add_executable(opus_smoke opus_smoke.c)
        target_link_libraries(opus_smoke PRIVATE rmobl_opus Opus::opus)
        add_test(NAME opus_smoke COMMAND opus_smoke)

        add_executable(opus_link_smoke opus_link_smoke.c)
        target_link_libraries(opus_link_smoke PRIVATE rmobl_opus reticulum_c::reticulum_c)
        add_test(NAME opus_link_smoke COMMAND opus_link_smoke)

        if(EMSCRIPTEN)
            # Run the standalone smoke executables directly with Node.
            target_link_options(opus_smoke PRIVATE "-sWASM_ASYNC_COMPILATION=0")
            target_link_options(opus_link_smoke PRIVATE "-sWASM_ASYNC_COMPILATION=0")
        endif()
    endif()
endif()

if(RMOBL_BUILD_CODEC2)
    # Codec2 is LGPL 2.1, so it has its own library, which can be replaced.
    add_library(rmobl_codec2 ${rmobl_library_type} codec2_codec.c)
    target_compile_features(rmobl_codec2 PRIVATE c_std_11)
    target_include_directories(rmobl_codec2 PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}")
    # codec2/version.h is generated into its build directory.
    target_include_directories(rmobl_codec2 PRIVATE
        "${codec2_SOURCE_DIR}/src" "${codec2_BINARY_DIR}")
    target_link_libraries(rmobl_codec2 PRIVATE codec2)
    if(ANDROID OR RMOBL_SHARED)
        target_link_options(rmobl_codec2 PRIVATE "-Wl,--exclude-libs,ALL")
    endif()

    if(BUILD_TESTING AND NOT CMAKE_CROSSCOMPILING)
        add_executable(codec2_smoke codec2_smoke.c)
        target_link_libraries(codec2_smoke PRIVATE rmobl_codec2)
        add_test(NAME codec2_smoke COMMAND codec2_smoke)
    endif()
endif()
