# WebRTC's audio processing, for its AEC3 echo canceller, built with meson from
# freedesktop's copy and linked statically. meson fetches Abseil at the version
# the library pins. Provides the target webrtc_apm.
include(ExternalProject)
find_program(MESON meson)
find_program(NINJA ninja)
if(NOT MESON OR NOT NINJA)
  message(FATAL_ERROR "Building RMobl's echo canceller needs meson and ninja")
endif()

set(_apm "${CMAKE_CURRENT_BINARY_DIR}/webrtc_apm")
set(_apm_library "${_apm}/librmobl_apm.a")
ExternalProject_Add(webrtc_apm_build
  URL https://freedesktop.org/software/pulseaudio/webrtc-audio-processing/webrtc-audio-processing-2.1.tar.xz
  URL_HASH SHA256=ae9302824b2038d394f10213cab05312c564a038434269f11dbf68f511f9f9fe
  PREFIX "${_apm}"
  SOURCE_DIR "${_apm}/source"
  BINARY_DIR "${_apm}/build"
  DOWNLOAD_EXTRACT_TIMESTAMP TRUE
  CONFIGURE_COMMAND ${CMAKE_COMMAND} -E env
    "CC=${CMAKE_C_COMPILER}" "CXX=${CMAKE_CXX_COMPILER}"
    ${MESON} setup --reconfigure <BINARY_DIR> <SOURCE_DIR>
    --buildtype=release --default-library=static --wrap-mode=forcefallback
  BUILD_COMMAND ${NINJA} -C <BINARY_DIR>
  INSTALL_COMMAND ${CMAKE_COMMAND} -DBINARY_DIR=<BINARY_DIR>
    "-DOUTPUT=${_apm_library}" "-DAR=${CMAKE_AR}"
    -P "${CMAKE_CURRENT_LIST_DIR}/merge_libraries.cmake"
  BUILD_BYPRODUCTS "${_apm_library}"
)

add_library(webrtc_apm STATIC IMPORTED GLOBAL)
set_target_properties(webrtc_apm PROPERTIES IMPORTED_LOCATION "${_apm_library}")
add_dependencies(webrtc_apm webrtc_apm_build)
# The headers, and Abseil's, are read from the sources once they are there.
set(WEBRTC_APM_INCLUDES
  "${_apm}/source/webrtc"
  "${_apm}/source/subprojects/abseil-cpp-20240722.0")
