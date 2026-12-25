# Puts the static libraries under BINARY_DIR, the audio processing and the parts
# of Abseil it uses, into the one library OUTPUT.
file(GLOB_RECURSE libraries "${BINARY_DIR}/*.a")
if(NOT libraries)
  message(FATAL_ERROR "No libraries under ${BINARY_DIR}")
endif()
set(script "create ${OUTPUT}\n")
foreach(library IN LISTS libraries)
  string(APPEND script "addlib ${library}\n")
endforeach()
string(APPEND script "save\nend\n")
file(WRITE "${OUTPUT}.mri" "${script}")
execute_process(COMMAND "${AR}" -M INPUT_FILE "${OUTPUT}.mri"
  RESULT_VARIABLE result)
if(result)
  message(FATAL_ERROR "Could not make ${OUTPUT}")
endif()
