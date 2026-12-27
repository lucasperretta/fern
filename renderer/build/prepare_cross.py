import os, shutil, subprocess, sys, re
from pathlib import Path
work = Path(__file__).resolve().parent
base = work / 'base'
thirdparty = base / 'thirdparty'
llvm = Path(os.environ['KOBO_LLVM_BIN'])
dependencies = work / 'sources'
generated = work / 'gen'
generated.mkdir(exist_ok=True)
source = Path(sys.argv[1]).resolve()
name = sys.argv[2]
project = work / ('pkg-' + name)
project.mkdir(exist_ok=True)
(generated / 'pnglibconf.h').write_bytes((dependencies / 'libpng/scripts/pnglibconf.h.prebuilt').read_bytes())
fribidi_config = (dependencies / 'fribidi/lib/fribidi-config.h.in').read_text()
for k, v in {'PACKAGE': 'fribidi', 'PACKAGE_NAME': 'GNU FriBidi', 'PACKAGE_BUGREPORT': '', 'FRIBIDI_VERSION': '1.0.16', 'FRIBIDI_MAJOR_VERSION': '1', 'FRIBIDI_MINOR_VERSION': '0', 'FRIBIDI_MICRO_VERSION': '16', 'FRIBIDI_INTERFACE_VERSION': '4', 'SIZEOF_INT': '4', 'FRIBIDI_MSVC_BUILD_PLACEHOLDER': '#undef FRIBIDI_BUILT_WITH_MSVC', 'configure_input': 'target configuration'}.items():
    fribidi_config = fribidi_config.replace('@' + k + '@', v)
(generated / 'fribidi-config.h').write_text(fribidi_config)
jpeg_config = (dependencies / 'libjpeg-turbo/src/jconfig.h.in').read_text().replace('@JPEG_LIB_VERSION@', '80').replace('@VERSION@', '3.2.0').replace('@LIBJPEG_TURBO_VERSION_NUMBER@', '3002000')
jpeg_config = re.sub('#cmakedefine (C_ARITH_CODING_SUPPORTED|D_ARITH_CODING_SUPPORTED|WITH_SIMD)', '#define \\1', jpeg_config)
jpeg_config = jpeg_config.replace('#cmakedefine RIGHT_SHIFT_IS_UNSIGNED 1', '/* #undef RIGHT_SHIFT_IS_UNSIGNED */')
(generated / 'jconfig.h').write_text(jpeg_config)
if not (dependencies / 'lunasvg' / '.extended').exists():
    for patch in ['cmake_tweaks.patch', 'extended.patch']:
        subprocess.run(['patch', '-s', '-p1', '-i', str(thirdparty / 'lunasvg' / patch)], cwd=dependencies / 'lunasvg', check=True)
    (dependencies / 'lunasvg' / '.extended').touch()
for filename in ['crsetup.h.cmake', 'CMakeLists.txt']:
    shutil.copyfile(thirdparty / 'kpvcrlib' / filename, project / filename)
if not (project / 'crengine').exists():
    (project / 'crengine').symlink_to(source, target_is_directory=True)
shutil.copyfile(thirdparty / 'lunasvg/xtended/xlunasvg.h', generated / 'xlunasvg.h')
includes = [generated, thirdparty / 'srell'] + [dependencies / v for v in ['freetype2/include', 'harfbuzz/src', 'libunibreak/src', 'fribidi/lib', 'libjpeg-turbo/src', 'libpng', 'libwebp/src', 'lunasvg/include', 'md4c/src', 'utf8proc', 'xxhash', 'zlib', 'zstd/lib', 'luajit/src']]
include_args = ' '.join(('"' + str(i) + '"' for i in includes))
(work / 'koreader_thirdparty_libs.cmake').write_text('add_library(crengine::crengine INTERFACE IMPORTED)\nset_property(TARGET crengine::crengine PROPERTY INTERFACE_INCLUDE_DIRECTORIES ' + include_args + ')\n')
(work / 'kovars.cmake').write_text('list(APPEND CMAKE_MODULE_PATH "' + str(work) + '")\n')
c_wrapper = (work / 'kobo-cxx').read_text().replace('clang++', 'clang').replace('-stdlib=libstdc++', '').replace('-isystem "$xtools/$triple/include/c++/14.2.0" -isystem "$xtools/$triple/include/c++/14.2.0/$triple" -isystem "$xtools/$triple/include/c++/14.2.0/backward"', '')
(work / 'kobo-cc').write_text(c_wrapper)
(work / 'kobo-cc').chmod(493)
(work / 'toolchain.cmake').write_text(f'set(CMAKE_SYSTEM_NAME Linux)\nset(CMAKE_SYSTEM_PROCESSOR arm)\nset(CMAKE_C_COMPILER "{work}/kobo-cc")\nset(CMAKE_CXX_COMPILER "{work}/kobo-cxx")\nset(CMAKE_AR "{llvm}/llvm-ar")\nset(CMAKE_RANLIB "{llvm}/llvm-ranlib")\nset(CMAKE_TRY_COMPILE_TARGET_TYPE STATIC_LIBRARY)\nset(CMAKE_POSITION_INDEPENDENT_CODE ON)\nset(CMAKE_C_FLAGS_INIT "-Qunused-arguments -fno-strict-aliasing")\nset(CMAKE_CXX_FLAGS_INIT "-Qunused-arguments -fno-strict-aliasing")\n')
libs = work / 'release/koreader/libs'
sonames = ['freetype.so.6', 'harfbuzz.so.0', 'unibreak.so.7', 'fribidi.so.0', 'jpeg.so.8', 'png16.so.16', 'webp.so.7', 'webpdemux.so.2', 'lunasvg.so', 'utf8proc.so.3', 'xxhash.so.0', 'z.so.1', 'zstd.so.1']
with (project / 'CMakeLists.txt').open('a') as f:
    f.write(f'''\nadd_library(md4c STATIC "{dependencies}/md4c/src/md4c.c" "{dependencies}/md4c/src/entity.c" "{dependencies}/md4c/src/md4c-html.c")\nset_target_properties(md4c PROPERTIES C_VISIBILITY_PRESET default)\nadd_library(koreader-cre SHARED "{base}/cre-{name}.cpp")\nset_target_properties(koreader-cre PROPERTIES CXX_VISIBILITY_PRESET hidden VISIBILITY_INLINES_HIDDEN ON BUILD_WITH_INSTALL_RPATH ON INSTALL_RPATH "$ORIGIN;$ORIGIN/libs")\nset_target_properties(koreader-cre PROPERTIES CXX_STANDARD 17)\ntarget_link_options(koreader-cre PRIVATE -Wl,--disable-new-dtags)\ntarget_link_libraries(koreader-cre PRIVATE crengine antiword chmlib md4c crengine::crengine {' '.join((str(libs / ('lib' + s)) for s in sonames))})\n''')
configure = ['cmake', '-S', str(project), '-B', str(work / ('build-' + name)), '-DCMAKE_TOOLCHAIN_FILE=' + str(work / 'toolchain.cmake'), '-DCMAKE_KOVARS=' + str(work / 'kovars.cmake'), '-DCMAKE_BUILD_TYPE=Release', '-DCMAKE_C_FLAGS_RELEASE=-O2 -DNDEBUG', '-DCMAKE_CXX_FLAGS_RELEASE=-O2 -DNDEBUG']
subprocess.run(configure, check=True)
