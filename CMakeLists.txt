cmake_minimum_required(VERSION 3.25)
file(STRINGS "${CMAKE_CURRENT_SOURCE_DIR}/VERSION" DIT_VERSION_LINES LIMIT_COUNT 1)
string(STRIP "${DIT_VERSION_LINES}" DIT_APP_VERSION)
string(REGEX MATCH "^[0-9]+\\.[0-9]+\\.[0-9]+" DIT_PROJECT_VERSION "${DIT_APP_VERSION}")
if(NOT DIT_PROJECT_VERSION)
    message(FATAL_ERROR "VERSION must contain a SemVer string like 0.1.0")
endif()
project(dit_studio VERSION ${DIT_PROJECT_VERSION} LANGUAGES CXX)
set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/VERSION")
set(DIT_VERSION_SHORT "${DIT_APP_VERSION}")
set(DIT_BUILD_NUMBER 0)
if(EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/build_number.txt")
    file(READ "${CMAKE_CURRENT_SOURCE_DIR}/build_number.txt" DIT_BUILD_NUMBER)
    string(STRIP "${DIT_BUILD_NUMBER}" DIT_BUILD_NUMBER)
    if(NOT DIT_BUILD_NUMBER MATCHES "^[0-9]+$")
        set(DIT_BUILD_NUMBER 0)
    endif()
endif()

include(CTest)

set(DIT_VERSION_SCRIPT ${CMAKE_CURRENT_SOURCE_DIR}/cmake/GenerateVersion.cmake)
set(DIT_GENERATED_VERSION_CPP ${CMAKE_CURRENT_BINARY_DIR}/generated/dit_version.cpp)
execute_process(
    COMMAND ${CMAKE_COMMAND}
        -DSOURCE_DIR=${CMAKE_CURRENT_SOURCE_DIR}
        -DBINARY_DIR=${CMAKE_CURRENT_BINARY_DIR}
        -P ${DIT_VERSION_SCRIPT}
    RESULT_VARIABLE DIT_VERSION_RESULT
)
if(NOT DIT_VERSION_RESULT EQUAL 0)
    message(FATAL_ERROR "Failed to generate DIT Studio version")
endif()
add_custom_target(dit_version ALL
    COMMAND ${CMAKE_COMMAND}
        -DSOURCE_DIR=${CMAKE_CURRENT_SOURCE_DIR}
        -DBINARY_DIR=${CMAKE_CURRENT_BINARY_DIR}
        -DINCREMENT_BUILD=TRUE
        -P ${DIT_VERSION_SCRIPT}
    BYPRODUCTS
        ${DIT_GENERATED_VERSION_CPP}
        ${CMAKE_CURRENT_BINARY_DIR}/generated/Info.plist
    COMMENT "Увеличение номера сборки"
)

find_package(ZLIB REQUIRED)
file(GLOB DIT_LUT_FILES CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/LUTs/*.cube")
set(DIT_EMBEDDED_LUTS_CPP ${CMAKE_CURRENT_BINARY_DIR}/generated/embedded_luts.cpp)
set(DIT_EMBEDDED_LUTS_HPP ${CMAKE_CURRENT_BINARY_DIR}/generated/embedded_luts.hpp)
add_custom_command(
    OUTPUT ${DIT_EMBEDDED_LUTS_CPP} ${DIT_EMBEDDED_LUTS_HPP}
    COMMAND ${CMAKE_COMMAND}
        -DSOURCE_DIR=${CMAKE_CURRENT_SOURCE_DIR}
        -DOUTPUT_DIR=${CMAKE_CURRENT_BINARY_DIR}/generated
        -P ${CMAKE_CURRENT_SOURCE_DIR}/cmake/EmbedLuts.cmake
    DEPENDS ${DIT_LUT_FILES} ${CMAKE_CURRENT_SOURCE_DIR}/cmake/EmbedLuts.cmake
    COMMENT "Встраивание LUT из LUTs/"
)
add_library(dit_core src/frame_contract.cpp src/scope_tools.cpp src/lut_cube.cpp src/zip_archive.cpp ${DIT_EMBEDDED_LUTS_CPP} ${DIT_GENERATED_VERSION_CPP})
add_dependencies(dit_core dit_version)
target_compile_features(dit_core PUBLIC cxx_std_20)
target_include_directories(dit_core PUBLIC ${CMAKE_CURRENT_SOURCE_DIR}/src ${CMAKE_CURRENT_BINARY_DIR}/generated)
target_link_libraries(dit_core PUBLIC ZLIB::ZLIB)
set_target_properties(dit_core PROPERTIES CXX_EXTENSIONS OFF)

if(BUILD_TESTING)
    add_executable(dit_core_tests tests/frame_contract_test.cpp)
    target_link_libraries(dit_core_tests PRIVATE dit_core)
    add_test(NAME dit_core_tests COMMAND dit_core_tests)
endif()

if(APPLE)
    enable_language(OBJCXX)
    set(DIT_APP_ICON ${CMAKE_CURRENT_BINARY_DIR}/AppIcon.icns)
    add_custom_command(
        OUTPUT ${DIT_APP_ICON}
        COMMAND ${CMAKE_COMMAND}
            -DSOURCE=${CMAKE_CURRENT_SOURCE_DIR}/icons/dit-icon2.png
            -DOUTPUT=${DIT_APP_ICON}
            -P ${CMAKE_CURRENT_SOURCE_DIR}/cmake/MakeIcon.cmake
        DEPENDS
            ${CMAKE_CURRENT_SOURCE_DIR}/icons/dit-icon2.png
            ${CMAKE_CURRENT_SOURCE_DIR}/cmake/MakeIcon.cmake
        COMMENT "Создание иконки приложения"
    )
    add_executable(dit_macos_probe MACOSX_BUNDLE src/macos_probe.mm ${DIT_APP_ICON})
    add_dependencies(dit_macos_probe dit_version)
    add_custom_target(dit_bundle_info ALL
        COMMAND ${CMAKE_COMMAND} -E copy_if_different
            ${CMAKE_CURRENT_BINARY_DIR}/generated/Info.plist
            $<TARGET_BUNDLE_CONTENT_DIR:dit_macos_probe>/Info.plist
        COMMENT "Обновление Info.plist в бандле"
    )
    add_dependencies(dit_bundle_info dit_version dit_macos_probe)
    set_source_files_properties(${DIT_APP_ICON} PROPERTIES MACOSX_PACKAGE_LOCATION "Resources")
    target_compile_features(dit_macos_probe PRIVATE cxx_std_20)
    set_target_properties(dit_macos_probe PROPERTIES
        OBJCXX_EXTENSIONS OFF
        MACOSX_BUNDLE_GUI_IDENTIFIER studio.dit.prototype
        MACOSX_BUNDLE_ICON_FILE "AppIcon.icns"
        MACOSX_BUNDLE_INFO_PLIST ${CMAKE_CURRENT_SOURCE_DIR}/src/Info.plist.in
    )
    target_compile_options(dit_macos_probe PRIVATE -fobjc-arc)
    target_link_libraries(dit_macos_probe PRIVATE dit_core "-framework AppKit" "-framework AVFoundation" "-framework CoreImage" "-framework CoreMedia" "-framework CoreVideo" "-framework ImageIO" "-framework QuartzCore" "-framework UniformTypeIdentifiers")
endif()
