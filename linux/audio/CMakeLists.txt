cmake_minimum_required(VERSION 3.13)
project(rmobl_voice_audio LANGUAGES CXX)

# Part of the Linux runner, and buildable alone for its test.
find_package(PkgConfig REQUIRED)
find_package(Threads REQUIRED)
pkg_check_modules(PULSE REQUIRED IMPORTED_TARGET libpulse-simple)

add_library(voice_audio STATIC voice_audio.cc)
target_compile_features(voice_audio PUBLIC cxx_std_14)
target_compile_options(voice_audio PRIVATE -Wall -Werror)
target_include_directories(voice_audio PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}")
target_link_libraries(voice_audio PRIVATE PkgConfig::PULSE Threads::Threads)

if(CMAKE_SOURCE_DIR STREQUAL CMAKE_CURRENT_SOURCE_DIR)
  add_executable(voice_audio_test voice_audio_test.cc)
  target_link_libraries(voice_audio_test PRIVATE voice_audio Threads::Threads)
endif()
