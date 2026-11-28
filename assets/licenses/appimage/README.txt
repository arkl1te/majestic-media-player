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


Game audio inside majestic-media-player: vgmstream
--------------------------------------------------
vgmstream (release r2168) is built into the program, with the two CELT versions
(0.6.1 and 0.11.0) it decodes some FSB files with. ISC-style license
(vgmstream.txt; it also covers the decoders vgmstream carries in its source) and
BSD-3-Clause (CELT.txt). Its other codecs are the Arch packages above (mpg123,
libvorbis, FFmpeg, speex).
Sources: https://github.com/vgmstream/vgmstream/tree/r2168
         https://downloads.xiph.org/releases/celt/celt-0.6.1.tar.gz
         https://downloads.xiph.org/releases/celt/celt-0.11.0.tar.gz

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
