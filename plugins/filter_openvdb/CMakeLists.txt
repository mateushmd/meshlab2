option(MESHLAB2_PLUGIN_FILTER_OPENVDB "OpenVDB filter plugin" ON)

if (NOT MESHLAB2_PLUGIN_FILTER_OPENVDB)
    message(STATUS "Skipping filter_test - plugin disabled")
    return()
endif()

find_path(LIBIGL_INCLUDE_DIR igl/igl_inline.h)
if (NOT LIBIGL_INCLUDE_DIR)
    message(FATAL_ERROR "filter_openvdb requires libigl headers (igl/igl_inline.h), or configure with -DMESHLAB2_PLUGIN_FILTER_OPENVDB=OFF.")
endif()

find_path(OPENVDB_HEADER_DIR openvdb/openvdb.h)
foreach(_dir IN ITEMS lib/cmake/OpenVDB share/openvdb)
    if (OPENVDB_HEADER_DIR AND EXISTS "${OPENVDB_HEADER_DIR}/../${_dir}/FindOpenVDB.cmake")
        list(APPEND CMAKE_MODULE_PATH "${OPENVDB_HEADER_DIR}/../${_dir}")
    endif()
endforeach()
find_package(OpenVDB)
if (NOT TARGET OpenVDB::openvdb)
    message(FATAL_ERROR "filter_openvdb requires OpenVDB, or configure with -DMESHLAB2_PLUGIN_FILTER_OPENVDB=OFF.")
endif()

# A static OpenVDB leaves its private dependencies to the consumer: FindOpenVDB looks
# Blosc up but does not put it on the target's link interface. A shared OpenVDB (Nix)
# links Blosc itself, and its c-blosc ships no CMake package, so the lookup is optional.
find_package(blosc CONFIG QUIET)

add_library(MeshLab2PluginFilterOpenVDB STATIC
    openvdbfilterplugin.h
    openvdbfilterplugin.cpp
)

target_include_directories(MeshLab2PluginFilterOpenVDB
    PUBLIC
        ${MESHLAB2_SOURCE_DIR}
        ${CMAKE_CURRENT_SOURCE_DIR}
        ${LIBIGL_INCLUDE_DIR}
)

target_link_libraries(MeshLab2PluginFilterOpenVDB
    PUBLIC
        MeshLab2Core
        Qt6::Core
        OpenVDB::openvdb
        $<IF:$<TARGET_EXISTS:blosc_static>,blosc_static,$<TARGET_NAME_IF_EXISTS:blosc_shared>>
)

target_compile_definitions(MeshLab2PluginFilterOpenVDB PRIVATE QT_NO_KEYWORDS)

qt_add_resources(MeshLab2PluginFilterOpenVDB "filter_openvdb_descriptors"
    PREFIX "/filters/meshlab2.filter.openvdb"
    FILES filters.json
)
