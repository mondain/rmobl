cmake_minimum_required(VERSION 3.13)
project(rmobl_voice_audio LANGUAGES C CXX)

# Part of the Linux runner, and buildable alone for its test.
find_package(PkgConfig REQUIRED)
find_package(Threads REQUIRED)
pkg_check_modules(PULSE REQUIRED IMPORTED_TARGET libpulse-simple)

include("${CMAKE_CURRENT_SOURCE_DIR}/webrtc_apm.cmake")

# A library of its own: the WebRTC headers need C++17, and warn.
add_library(echo_canceller STATIC echo_canceller.cc)
add_dependencies(echo_canceller webrtc_apm_build)
target_compile_features(echo_canceller PRIVATE cxx_std_17)
target_compile_definitions(echo_canceller PRIVATE WEBRTC_POSIX WEBRTC_LINUX)
target_include_directories(echo_canceller PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}")
# -isystem directories must exist when the build is generated.
foreach(directory IN LISTS WEBRTC_APM_INCLUDES)
  file(MAKE_DIRECTORY "${directory}")
  target_include_directories(echo_canceller SYSTEM PRIVATE "${directory}")
endforeach()
target_link_libraries(echo_canceller PRIVATE webrtc_apm Threads::Threads)

add_library(voice_audio STATIC voice_audio.cc)
target_link_libraries(voice_audio PRIVATE echo_canceller)
target_compile_features(voice_audio PUBLIC cxx_std_14)
target_compile_options(voice_audio PRIVATE -Wall -Werror)
target_include_directories(voice_audio PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}")
target_link_libraries(voice_audio PRIVATE PkgConfig::PULSE Threads::Threads)

if(CMAKE_SOURCE_DIR STREQUAL CMAKE_CURRENT_SOURCE_DIR)
  add_executable(voice_audio_test voice_audio_test.cc)
  target_link_libraries(voice_audio_test PRIVATE voice_audio Threads::Threads)
  add_executable(echo_canceller_test echo_canceller_test.cc)
  target_link_libraries(echo_canceller_test PRIVATE voice_audio)
endif()
