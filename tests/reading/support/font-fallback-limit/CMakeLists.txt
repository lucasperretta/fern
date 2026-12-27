# The probe of tests/reading/font-fallback-limit.py for one CREngine source tree (-DCRENGINE_DIR).
# The engine comes from tests/sentence-pagination, all of it built with the address checker.
cmake_minimum_required(VERSION 3.20)
project(font_fallback_limit LANGUAGES CXX C)
set(CMAKE_CXX_STANDARD 17)
add_compile_options(-fsanitize=address)
add_link_options(-fsanitize=address)
add_subdirectory("${CMAKE_CURRENT_SOURCE_DIR}/../../../sentence-pagination" book EXCLUDE_FROM_ALL)
target_compile_options(cre PRIVATE -w)
add_executable(limit-probe probe.cpp)
target_link_libraries(limit-probe PRIVATE cre)
