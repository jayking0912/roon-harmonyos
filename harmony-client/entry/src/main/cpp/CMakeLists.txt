cmake_minimum_required(VERSION 3.5.0)
project(oh_roon_audio)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

set(NATIVERENDER_ROOT_PATH ${CMAKE_CURRENT_SOURCE_DIR})

if(DEFINED PACKAGE_FIND_FILE)
    include(${PACKAGE_FIND_FILE})
endif()

include_directories(${NATIVERENDER_ROOT_PATH})

add_library(oh_roon_audio SHARED
    ring_buffer.cpp
    frame_protocol.cpp
    oh_audio_engine.cpp
    napi_init.cpp
)

target_compile_definitions(oh_roon_audio PRIVATE __OHOS__=1)

target_link_libraries(oh_roon_audio PUBLIC
    libace_napi.z.so
    libhilog_ndk.z.so
    libohaudio.so
    libnative_media_codecbase.so
    libnative_media_acodec.so
    libnative_media_core.so
)
