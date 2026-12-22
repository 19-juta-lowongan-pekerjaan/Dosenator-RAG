# Builds libdosenator_llm (the on-device RWKV-V7 engine) together with llama.cpp.
#
# Android (Gradle externalNativeBuild): llama.cpp/ggml are shared libraries and
# the ggml CPU backend is built in several variants (armv8.0 ... armv9.2) that
# are chosen at runtime, so old phones work and new ones use DOTPROD/I8MM/SME.
# Windows (Flutter desktop, used for testing): everything static in one DLL.
cmake_minimum_required(VERSION 3.18)
project(dosenator_llm LANGUAGES C CXX)

set(CMAKE_C_STANDARD 11)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
if(NOT CMAKE_BUILD_TYPE)
  set(CMAKE_BUILD_TYPE Release)
endif()

set(LLAMA_DIR ${CMAKE_CURRENT_LIST_DIR}/llama.cpp)
if(NOT EXISTS ${LLAMA_DIR}/CMakeLists.txt)
  message(FATAL_ERROR "llama.cpp tidak ditemukan di ${LLAMA_DIR}. Jalankan native/fetch_llama.ps1 dulu.")
endif()

# Only the core library: no tools, server, examples, tests or networking.
set(LLAMA_BUILD_COMMON   OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_TESTS    OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_TOOLS    OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_SERVER   OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_APP      OFF CACHE BOOL "" FORCE)
set(LLAMA_CURL           OFF CACHE BOOL "" FORCE)
set(LLAMA_OPENSSL        OFF CACHE BOOL "" FORCE)
set(GGML_OPENMP          OFF CACHE BOOL "" FORCE)
set(GGML_LLAMAFILE       OFF CACHE BOOL "" FORCE)

if(ANDROID)
  set(BUILD_SHARED_LIBS ON  CACHE BOOL "" FORCE)
  set(GGML_NATIVE       OFF CACHE BOOL "" FORCE)
  set(GGML_BACKEND_DL   ON  CACHE BOOL "" FORCE)
  if(ANDROID_ABI STREQUAL "arm64-v8a")
    set(GGML_SYSTEM_ARCH "ARM" CACHE STRING "" FORCE)
    set(GGML_CPU_ALL_VARIANTS ON CACHE BOOL "" FORCE)
  else()
    # x86_64 is for the emulator on a PC: one CPU backend at Haswell level
    # (AVX2/FMA/F16C). Cross-compiling would otherwise leave only SSE3.
    set(GGML_CPU_ALL_VARIANTS OFF CACHE BOOL "" FORCE)
    foreach(isa GGML_SSE42 GGML_AVX GGML_AVX2 GGML_BMI2 GGML_FMA GGML_F16C)
      set(${isa} ON CACHE BOOL "" FORCE)
    endforeach()
  endif()
else()
  set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
  set(GGML_BACKEND_DL   OFF CACHE BOOL "" FORCE)
  set(GGML_NATIVE       ON  CACHE BOOL "" FORCE)
  set(CMAKE_POSITION_INDEPENDENT_CODE ON)
endif()

if(ANDROID)
  # Gradle packages every shared library of the build, CPU variants included.
  add_subdirectory(${LLAMA_DIR} llama-build)
else()
  # Keep llama.cpp's install rules out of the Flutter bundle.
  add_subdirectory(${LLAMA_DIR} llama-build EXCLUDE_FROM_ALL)
endif()

add_library(dosenator_llm SHARED ${CMAKE_CURRENT_LIST_DIR}/dosenator_llm.cpp)
target_link_libraries(dosenator_llm PRIVATE llama ggml)
target_include_directories(dosenator_llm PRIVATE ${CMAKE_CURRENT_LIST_DIR})
if(GGML_BACKEND_DL)
  target_compile_definitions(dosenator_llm PRIVATE DZ_BACKEND_DL=1)
endif()

if(ANDROID)
  target_link_libraries(dosenator_llm PRIVATE log android)
  # 16 KB page alignment (required for Android 15+ devices / Play Store)
  target_link_options(dosenator_llm PRIVATE "-Wl,-z,max-page-size=16384")
  # The CPU variants are loaded with dlopen, so they must be built too.
  if(GGML_CPU_ALL_VARIANTS)
    foreach(v android_armv8.0_1 android_armv8.2_1 android_armv8.2_2 android_armv8.6_1
              android_armv9.0_1 android_armv9.2_1 android_armv9.2_2)
      if(TARGET ggml-cpu-${v})
        add_dependencies(dosenator_llm ggml-cpu-${v})
      endif()
    endforeach()
  elseif(TARGET ggml-cpu)
    add_dependencies(dosenator_llm ggml-cpu)
  endif()
endif()
