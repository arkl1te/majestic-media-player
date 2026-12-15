Majestic Media Player for Linux (AppImage): licenses
====================================================

Majestic Media Player itself is under the ISC license (Majestic-Media-Player.txt).
The AppImage comes with the libraries and programs below, each under its own
license. They are separate files, used unchanged but for libpipewire (below),
and you may replace any of them with another build (extract the AppImage with
--appimage-extract).


The libraries and programs: Arch Linux packages
-----------------------------------------------
Everything the player runs with (libmpv and FFmpeg, glibc, Mesa, libopenmpt,
and ffmpeg, ffprobe and curl, which it starts) comes unchanged from Arch Linux's
packages as they were on the date in appimage/INDEX.txt, except libpipewire:
the same version, built again from its source as Arch builds it, with one fix
from PipeWire's own repository (commit 2aee8b4, "thread-loop: avoid race
between enter() and invoke()"; patches/pipewire.patch in Majestic Media
Player's source) so that the player doesn't freeze opening a file where no
sound server runs. Its license is unchanged (MIT, appimage/libpipewire).
INDEX.txt lists each package with its version, its license and where the
license text is in this folder:

  libmpv/<library>     the same library's license as in the Windows build
  Mesa.txt, LLVM.txt   Mesa (with its Vulkan drivers) and LLVM
  mpv-Copyright.txt    mpv
  appimage/<package>   the license files Arch ships with the package
  appimage/common/     standard license texts (LGPL, ...) for packages that
                       ship none of their own
  appimage/manual/     notices Arch's package doesn't carry, from the
                       package's source

License:  The libmpv in it is GNU General Public License, version 3 (GPL-3.0.txt):
          mpv is GPLv2-or-later (mpv-Copyright.txt), and Arch's FFmpeg is
          configured with --enable-gpl --enable-version3, x264, x265 and
          Rubber Band, which makes it as a whole GPLv3.
Source:   https://gitlab.archlinux.org/archlinux/packaging/packages/<package>
          (each package's PKGBUILD, naming its upstream source and patches);
          the built packages as of that date:
          https://archive.archlinux.org/repos/ (by date) and
          https://archive.archlinux.org/packages/

You may ask for the complete corresponding source of any GPL or LGPL library
shipped here, for at least three years from the release you got it with, by
opening an issue on Majestic Media Player's GitHub repository.


What makes it an AppImage
-------------------------
uruntime, sharun, anylinux.so and cross-libc-dlopen, under the MIT license
(appimage/AppImage-tools.txt).


The plugins (share/majestic-media-player/plugins/<id>/)
--------------------------------------------------------
Each plugin that comes with the player (Game Audio, ModArchive Music) is a project
of its own, its license files in its folder (licenses/), which say what it is
built with (Game Audio: vgmstream). What they link from the system (Game Audio:
mpg123, libvorbis, FFmpeg, speex) is among the Arch packages above.

Nim and the Nim libraries inside majestic-media-player
------------------------------------------------------
Majestic Media Player is written in Nim, whose standard library and runtime are
built into it: MIT (nim/Nim.txt). Source: https://github.com/nim-lang/Nim
These libraries are built into it too, each at the commit given: MIT, each one's
license in nim/<name>.txt.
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
(urlly is in the Windows build alone.)
silky and fluffy declare the MIT License but ship no license file: theirs give
the MIT text with the author their package names. silky, pixie and windy are
built with small fixes of this project's (patches/ in its source).

Fonts inside majestic-media-player
----------------------------------
IBM Plex Sans and IBM Plex Mono, SIL Open Font License 1.1 (IBM-Plex-OFL.txt).
Source: https://github.com/IBM/plex

The visualizer (Advanced Visualization Studio) and its built-in presets
-----------------------------------------------------------------------
AVS 2.81d, ported from the source Nullsoft released under a BSD license in 2005, and the
presets that came with it. Some third-party effects follow grandchild's fork, and the
Convolution Filter is also Copyright 2002 Tom Holden. BSD licenses (AVS-Nullsoft-BSD.txt).
Sources: https://github.com/visbot/vis_avs, https://github.com/grandchild/vis_avs and
https://github.com/tholden/AVSConvolutionFilter
