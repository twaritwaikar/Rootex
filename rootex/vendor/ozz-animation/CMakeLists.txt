file(GLOB_RECURSE OzzSources src/*.cc)
file(GLOB_RECURSE OzzHeaders include/*.h src/*.h)

set(ROOTEX_INCLUDES
    ${ROOTEX_INCLUDES}
    ${CMAKE_CURRENT_LIST_DIR}/include/
CACHE INTERNAL "")

add_library(Ozz STATIC ${OzzSources} ${OzzHeaders})
set_property(TARGET Ozz PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>DLL")
set_property(TARGET Ozz PROPERTY CXX_STANDARD 17)

target_include_directories(Ozz PRIVATE
    include/
    src/
)
