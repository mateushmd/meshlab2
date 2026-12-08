option(MESHLAB2_PLUGIN_FILTER_TEST "Test filter plugin" ON)

if (NOT MESHLAB2_PLUGIN_FILTER_TEST)
    message(STATUS "Skipping filter_test - plugin disabled")
    return()
endif()

find_path(LIBIGL_INCLUDE_DIR igl/igl_inline.h)
if (NOT LIBIGL_INCLUDE_DIR)
    message(FATAL_ERROR "filter_test requires libigl headers (igl/igl_inline.h), or configure with -DMESHLAB2_PLUGIN_FILTER_TEST=OFF.")
endif()

find_path(OPENVDB_HEADER_DIR openvdb/openvdb.h)
foreach(_dir IN ITEMS lib/cmake/OpenVDB share/openvdb)
    if (OPENVDB_HEADER_DIR AND EXISTS "${OPENVDB_HEADER_DIR}/../${_dir}/FindOpenVDB.cmake")
        list(APPEND CMAKE_MODULE_PATH "${OPENVDB_HEADER_DIR}/../${_dir}")
    endif()
endforeach()
find_package(OpenVDB)
if (NOT TARGET OpenVDB::openvdb)
    message(FATAL_ERROR "filter_test requires OpenVDB, or configure with -DMESHLAB2_PLUGIN_FILTER_TEST=OFF.")
endif()

add_library(MeshLab2PluginFilterTest STATIC
    testfilterplugin.h
    testfilterplugin.cpp
)

target_include_directories(MeshLab2PluginFilterTest
    PUBLIC
        ${MESHLAB2_SOURCE_DIR}
        ${CMAKE_CURRENT_SOURCE_DIR}
        ${LIBIGL_INCLUDE_DIR}
)

target_link_libraries(MeshLab2PluginFilterTest
    PUBLIC
        MeshLab2Core
        Qt6::Core
        OpenVDB::openvdb
)

qt_add_resources(MeshLab2PluginFilterTest "filter_test_descriptors"
    PREFIX "/filters/meshlab2.filter.test"
    FILES filters.json
)
