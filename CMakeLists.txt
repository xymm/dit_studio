cmake_minimum_required(VERSION 3.25)
project(dit_studio LANGUAGES CXX)

include(CTest)

add_library(dit_core src/frame_contract.cpp src/scope_tools.cpp src/lut_cube.cpp)
target_compile_features(dit_core PUBLIC cxx_std_20)
target_include_directories(dit_core PUBLIC ${CMAKE_CURRENT_SOURCE_DIR}/src)
set_target_properties(dit_core PROPERTIES CXX_EXTENSIONS OFF)

if(BUILD_TESTING)
    add_executable(dit_core_tests tests/frame_contract_test.cpp)
    target_link_libraries(dit_core_tests PRIVATE dit_core)
    add_test(NAME dit_core_tests COMMAND dit_core_tests)
endif()

if(APPLE)
    enable_language(OBJCXX)
    configure_file(src/Info.plist.in ${CMAKE_CURRENT_BINARY_DIR}/Info.plist @ONLY)
    add_executable(dit_macos_probe MACOSX_BUNDLE src/macos_probe.mm)
    target_compile_features(dit_macos_probe PRIVATE cxx_std_20)
    set_target_properties(dit_macos_probe PROPERTIES
        OBJCXX_EXTENSIONS OFF
        MACOSX_BUNDLE_GUI_IDENTIFIER studio.dit.prototype
        MACOSX_BUNDLE_INFO_PLIST ${CMAKE_CURRENT_BINARY_DIR}/Info.plist
    )
    target_compile_options(dit_macos_probe PRIVATE -fobjc-arc)
    target_link_libraries(dit_macos_probe PRIVATE dit_core "-framework AppKit" "-framework AVFoundation" "-framework CoreImage" "-framework CoreMedia" "-framework CoreVideo" "-framework ImageIO" "-framework QuartzCore" "-framework UniformTypeIdentifiers")
endif()
