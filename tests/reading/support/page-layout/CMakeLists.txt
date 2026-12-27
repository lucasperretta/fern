# The page layout probes for one CREngine source tree (-DCRENGINE_DIR). The engine and the whole-book
# probe come from tests/sentence-pagination; page-probe is the one the single scenarios use.
cmake_minimum_required(VERSION 3.20)
project(page_layout_probes LANGUAGES CXX C)
set(CMAKE_CXX_STANDARD 17)
add_subdirectory("${CMAKE_CURRENT_SOURCE_DIR}/../../../sentence-pagination" book)
target_compile_options(cre PRIVATE -w)
add_executable(page-probe page-probe.cpp)
target_link_libraries(page-probe PRIVATE cre)
