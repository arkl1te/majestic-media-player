Majestic Media Player for Windows: licenses
============================================

Majestic Media Player itself is under the ISC license (Majestic-Media-Player.txt).
It comes with the libraries below, each under its own license. They are separate
files, used unchanged, and you may replace any of them with another build.


libmpv-2.dll: mpv, with FFmpeg and the libraries it is built with
------------------------------------------------------------------
License:  GNU General Public License, version 3 (GPL-3.0.txt).
          mpv is GPLv2-or-later (mpv-Copyright.txt); this build includes FFmpeg
          configured with --enable-gpl --enable-version3, x264, x265 and
          Rubber Band, which makes the DLL as a whole GPLv3.
Build:    shinchiro/mpv-winbuild-cmake, release 20261210, recipe commit
          75033c1e5b207aee88d0c44a5839331ba64dfb5d, mpv commit afd386480c.
Source:   https://github.com/mpv-player/mpv/tree/afd386480c
          https://github.com/shinchiro/mpv-winbuild-cmake/tree/75033c1e5b207aee88d0c44a5839331ba64dfb5d
          (packages/*.cmake there names every library in it and where it comes from)
          The build itself, unchanged:
          https://github.com/arkl1te/majestic-media-player/releases/tag/libmpv-20261210
Includes: 89 libraries (FFmpeg, x264, x265, dav1d, libass, FreeType, OpenSSL...).
          Each one's license files, as of this build, are in libmpv\, listed
          with their source and commit in libmpv\INDEX.txt.

You may ask for the complete corresponding source of libmpv-2.dll as shipped
here, for at least three years from the release you got it with, by opening
an issue on Majestic Media Player's GitHub repository.


libopenmpt.dll, openmpt-*.dll: libopenmpt 0.8.9 (the tracker chart)
--------------------------------------------------------------------
From:     https://lib.openmpt.org/files/libopenmpt/dev/libopenmpt-0.8.9+release.dev.windows.vs2022.zip
          (the official build, unchanged). Source, with the mpg123, ogg, vorbis and zlib it
          was built from: https://lib.openmpt.org/files/libopenmpt/src/libopenmpt-0.8.9+release.msvc.zip
Licenses (libopenmpt/, copied from that package):
  libopenmpt.dll       BSD-3-Clause (LICENSE.txt, License.mpt.BSD-3-Clause.txt,
                       License.mpt.BSL-1.0.txt)
  openmpt-mpg123.dll   mpg123: GNU LGPL 2.1 (License.mpg123.txt, License.mpg123.Authors.txt)
                       Source: in libopenmpt's source package above (include/mpg123/).
  openmpt-ogg.dll      libogg: BSD-3-Clause (License.ogg.txt)
  openmpt-vorbis.dll   libvorbis: BSD-3-Clause (License.Vorbis.txt)
  openmpt-zlib.dll     zlib: zlib license (License.zlib.txt)


cpu\opengl32.dll, cpu\libgallium_wgl.dll: Mesa 26.2.4 (software OpenGL)
-------------------------------------------------------------------------
From:     https://github.com/pal1000/mesa-dist-win/releases/tag/26.2.4 (MSVC build)
License:  Mostly MIT; some files Apache-2.0, BSL-1.0 or SGI-B-2.0 (Mesa.txt).
          Source: https://gitlab.freedesktop.org/mesa/mesa/-/tree/mesa-26.2.4
Includes: LLVM 23.1.2 (85ac560262434c9ccfc0c183ec22d4138ed647fb), Apache-2.0 with
          LLVM exceptions (LLVM.txt). Source: https://github.com/llvm/llvm-project


The plugins (plugins\<id>\)
---------------------------
Each plugin that comes with the player (Game Audio, ModArchive Music) is a project
of its own, its license files in its folder: plugins\<id>\licenses\, which say
what it is built with and ships (Game Audio: vgmstream and its codec DLLs).

Nim and the Nim libraries inside majestic-media-player.exe
----------------------------------------------------------
Majestic Media Player is written in Nim, whose standard library and runtime are
built into it: MIT (nim\Nim.txt). Source: https://github.com/nim-lang/Nim
These libraries are built into it too, each at the commit given: MIT, each one's
license in nim\<name>.txt.
  bumpy    https://github.com/treeform/bumpy at dc9a3d6d15
  chroma   https://github.com/treeform/chroma at 2381748f92
  crunchy  https://github.com/guzba/crunchy at 98eb652698
  flatty   https://github.com/treeform/flatty at 05d878b397
  fluffy   https://github.com/treeform/fluffy at 2012906732
  jsony    https://github.com/treeform/jsony at bb647e1ca2
  nimsimd  https://github.com/guzba/nimsimd at 3f6b2668ff
  opengl   https://github.com/nim-lang/opengl at 8e2e098f82
  pixie    https://github.com/treeform/pixie at 5eda4949a3
  shady    https://github.com/treeform/shady at f9ab26d946
  silky    https://github.com/treeform/silky at b7f59fb767
  urlly    https://github.com/treeform/urlly at 99784779f0
  vmath    https://github.com/treeform/vmath at ddfcd73857
  windy    https://github.com/treeform/windy at d3d92f5dec
  ws       https://github.com/treeform/ws at cbb8f763b4
  zippy    https://github.com/guzba/zippy at a99f6a7d8a
(ws is in the Linux build alone.)
silky and fluffy declare the MIT License but ship no license file: theirs give
the MIT text with the author their package names. silky, pixie and windy are
built with small fixes of this project's (patches/ in its source).

Fonts inside majestic-media-player.exe
--------------------------------------
IBM Plex Sans and IBM Plex Mono, SIL Open Font License 1.1 (IBM-Plex-OFL.txt).
Source: https://github.com/IBM/plex

The visualizer (Advanced Visualization Studio) and its built-in presets
-----------------------------------------------------------------------
AVS 2.81d, ported from the source Nullsoft released under a BSD license in 2005, and the
presets that came with it. Some third-party effects follow grandchild's fork, and the
Convolution Filter is also Copyright 2002 Tom Holden. BSD licenses (AVS-Nullsoft-BSD.txt).
Sources: https://github.com/visbot/vis_avs, https://github.com/grandchild/vis_avs and
https://github.com/tholden/AVSConvolutionFilter
