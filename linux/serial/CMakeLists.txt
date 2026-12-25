cmake_minimum_required(VERSION 3.13)
project(rmobl_serial_port LANGUAGES CXX)

# Part of the Linux runner, and buildable alone for its test.
find_package(Threads REQUIRED)

add_library(serial_port STATIC serial_port.cc)
target_compile_features(serial_port PUBLIC cxx_std_14)
target_compile_options(serial_port PRIVATE -Wall -Werror)
target_include_directories(serial_port PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}")
target_link_libraries(serial_port PRIVATE Threads::Threads)

if(CMAKE_SOURCE_DIR STREQUAL CMAKE_CURRENT_SOURCE_DIR)
  enable_testing()
  add_executable(serial_port_test serial_port_test.cc)
  target_link_libraries(serial_port_test PRIVATE serial_port Threads::Threads)
  add_test(NAME serial_port_test COMMAND serial_port_test)
  set_tests_properties(serial_port_test PROPERTIES TIMEOUT 30)
endif()
