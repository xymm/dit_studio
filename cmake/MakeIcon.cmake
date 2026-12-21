if(NOT DEFINED SOURCE OR NOT DEFINED OUTPUT)
    message(FATAL_ERROR "MakeIcon.cmake requires SOURCE and OUTPUT")
endif()
if(NOT EXISTS "${SOURCE}")
    message(FATAL_ERROR "Icon source not found: ${SOURCE}")
endif()

get_filename_component(output_dir "${OUTPUT}" DIRECTORY)
set(iconset "${output_dir}/AppIcon.iconset")
file(REMOVE_RECURSE "${iconset}")
file(MAKE_DIRECTORY "${iconset}")

set(icon_sizes
    "16:icon_16x16.png"
    "32:icon_16x16@2x.png"
    "32:icon_32x32.png"
    "64:icon_32x32@2x.png"
    "128:icon_128x128.png"
    "256:icon_128x128@2x.png"
    "256:icon_256x256.png"
    "512:icon_256x256@2x.png"
    "512:icon_512x512.png"
    "1024:icon_512x512@2x.png"
)
foreach(item IN LISTS icon_sizes)
    string(REPLACE ":" ";" parts "${item}")
    list(GET parts 0 size)
    list(GET parts 1 filename)
    execute_process(
        COMMAND /usr/bin/sips -z ${size} ${size} "${SOURCE}" --out "${iconset}/${filename}"
        RESULT_VARIABLE result
        OUTPUT_QUIET
        ERROR_VARIABLE error
    )
    if(NOT result EQUAL 0)
        message(FATAL_ERROR "sips failed for ${filename}: ${error}")
    endif()
endforeach()

execute_process(
    COMMAND /usr/bin/iconutil -c icns "${iconset}" -o "${OUTPUT}"
    RESULT_VARIABLE result
    OUTPUT_QUIET
    ERROR_VARIABLE error
)
if(NOT result EQUAL 0)
    message(FATAL_ERROR "iconutil failed: ${error}")
endif()
file(REMOVE_RECURSE "${iconset}")
