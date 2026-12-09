// Test-only configuration for a desktop CRe text renderer.
#ifndef CRSETUP_H_INCLUDED
#define CRSETUP_H_INCLUDED
#define LINUX 1
#define _LINUX 1
#define USE_ZLIB                             1
#define USE_ZSTD                             1
#define DOCUMENT_CACHING_MIN_SIZE            0x10000
#define DOCUMENT_CACHING_SIZE_THRESHOLD      0x100000
#define CHM_SUPPORT_ENABLED 0
#define CR3_ANTIWORD_PATCH 0
#define ENABLE_ANTIWORD 0
#define USE_MD4C 0
#define CR_EMULATE_GETTEXT                   1
#define ARBITRARY_IMAGE_SCALE_ENABLED        1
#define MAX_IMAGE_SCALE_MUL                  2
#define USE_GIF 0
#define USE_LIBJPEG                          1
#define USE_LIBPNG                           1
#define USE_LIBWEBP 0
#define USE_LUNASVG 0
#define USE_NANOSVG                          0
#define MATHML_SUPPORT                       1
#define USE_SRELL_REGEX 0
#define COLOR_BACKBUFFER                     1
#define CR_INTERNAL_PAGE_ORIENTATION         1
#define GRAY_BACKBUFFER_BITS                 2
#define GRAY_INVERSE                         0
#ifdef HAVE_OFF64_T
# define HAVE_STAT64                         1
# define _LARGEFILE64_SOURCE                 1
#endif
#define LVLONG_FILE_SUPPORT                  0
#define USE_ANSI_FILES                       1
#define FILE_STREAM_BUFFER_SIZE              0x20000
#define ZIP_STREAM_BUFFER_SIZE               0x40000
#define CR_USE_THREADS                       0
#define LDOM_USE_OWN_MEM_MAN                 1
#define USE_LIMITED_FONT_SIZES_SET           0
#define USE_BITMAP_FONTS                     0
#define USE_WIN32_FONTS                      0
#define USE_GLYPHCACHE_HASHTABLE             0
#define GLYPH_CACHE_SIZE                     0x40000
#define ALLOW_KERNING                        1
#define USE_FONTCONFIG                       0
#define USE_FREETYPE                         1
#define USE_FRIBIDI 0
#define USE_HARFBUZZ                         1
#define USE_LIBUNIBREAK 0
#define USE_UTF8PROC                         1
#define CR_ENABLE_PAGE_IMAGE_CACHE           0
#endif
