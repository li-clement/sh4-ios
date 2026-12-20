cmake_minimum_required(VERSION 3.20)
project(sh4nx C)

if(NOT CMAKE_BUILD_TYPE)
  set(CMAKE_BUILD_TYPE RelWithDebInfo)
endif()

file(GLOB GEN CONFIGURE_DEPENDS src/recomp/gen/*.c)
file(GLOB RT CONFIGURE_DEPENDS src/runtime/*.c src/win32/*.c src/d3d8/*.c src/game/*.c)

add_executable(sh4 ${GEN} ${RT})
target_include_directories(sh4 PRIVATE src/recomp/gen)
# Lifted code relies on wrapping arithmetic and type punning through guest memory.
target_compile_options(sh4 PRIVATE -fwrapv -fno-strict-aliasing)
set_source_files_properties(${GEN} PROPERTIES COMPILE_OPTIONS "-w")
# The launcher's images are built into the binary (src/d3d8/launcher.c).
file(SHA1 ${CMAKE_SOURCE_DIR}/assets/splash.bmp SPLASH_SHA1)
set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS assets/splash.bmp)
set_source_files_properties(src/d3d8/launcher.c PROPERTIES COMPILE_DEFINITIONS
                            "SRC_DIR=\"${CMAKE_SOURCE_DIR}\";SPLASH_SHA1=\"${SPLASH_SHA1}\""
                            OBJECT_DEPENDS "${CMAKE_SOURCE_DIR}/assets/splash.bmp;${CMAKE_SOURCE_DIR}/assets/logo.bmp;${CMAKE_SOURCE_DIR}/assets/font.bmp")

# The movies (src/game/movie.c): FFmpeg's MPEG-1 decoders. On Fedora: dnf install ffmpeg-free-devel.
find_package(PkgConfig REQUIRED)
pkg_check_modules(FFMPEG REQUIRED IMPORTED_TARGET libavformat libavcodec libswscale libswresample libavutil)
target_link_libraries(sh4 PRIVATE PkgConfig::FFMPEG)

if(NINTENDO_SWITCH)
  # Built with the devkitPro toolchain (tools/build-switch.sh); OpenGL comes through EGL and mesa.
  target_include_directories(sh4 PRIVATE ${DEVKITPRO}/portlibs/switch/include)
  target_link_libraries(sh4 PRIVATE SDL2 EGL glapi drm_nouveau stdc++ pthread m)
  nx_generate_nacp(sh4.nacp NAME "Silent Hill 4" AUTHOR "sh4-nx" VERSION "0.01")
  nx_create_nro(sh4 OUTPUT sh4-nx.nro NACP sh4.nacp NOICON)
else()
  # GL is loaded at run time through SDL (src/d3d8/gl.c), so nothing links libGL.
  option(SH4_GLES3 "Use OpenGL ES 3.0 backend (ANGLE Metal / iOS)" OFF)
  set(ANGLE_LIB_DIR "" CACHE PATH "Optional directory containing libEGL.dylib / libGLESv2.dylib for macOS ANGLE")
  find_package(SDL2 REQUIRED)
  if(SH4_GLES3)
    target_compile_definitions(sh4 PRIVATE SH4_GLES3=1)
  endif()
  if(APPLE)
    target_compile_definitions(sh4 PRIVATE GL_SILENCE_DEPRECATION)
    target_link_options(sh4 PRIVATE -Wl,-stack_size,0x1000000)
    if(ANGLE_LIB_DIR)
      target_link_options(sh4 PRIVATE "-Wl,-rpath,${ANGLE_LIB_DIR}")
    endif()
    # Homebrew SDL2::SDL2 exposes .../include/SDL2, while sources include <SDL2/SDL.h>.
    get_target_property(_sdl2_inc SDL2::SDL2 INTERFACE_INCLUDE_DIRECTORIES)
    foreach(_d IN LISTS _sdl2_inc)
      get_filename_component(_parent "${_d}" DIRECTORY)
      target_include_directories(sh4 PRIVATE "${_parent}")
    endforeach()
  endif()
  target_link_libraries(sh4 PRIVATE SDL2::SDL2 m pthread)
endif()
