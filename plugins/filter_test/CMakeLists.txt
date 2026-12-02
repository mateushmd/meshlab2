option(MESHLAB2_PLUGIN_FILTER_TEST "Test filter plugin" ON)

if (NOT MESHLAB2_PLUGIN_FILTER_TEST)
    message(STATUS "Skipping filter_test - plugin disabled")
    return()
endif()

add_library(MeshLab2PluginFilterTest STATIC
    testfilterplugin.h
    testfilterplugin.cpp
)

target_include_directories(MeshLab2PluginFilterTest
    PUBLIC
        ${MESHLAB2_SOURCE_DIR}
        ${CMAKE_CURRENT_SOURCE_DIR}
)

target_link_libraries(MeshLab2PluginFilterTest
    PUBLIC
        MeshLab2Core
        Qt6::Core
)

qt_add_resources(MeshLab2PluginFilterTest "filter_test_descriptors"
    PREFIX "/filters/meshlab2.filter.test"
    FILES filters.json
)
