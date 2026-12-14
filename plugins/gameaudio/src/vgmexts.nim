## The file extensions played through vgmstream (vgm.nim): libvgmstream's
## own list (libvgmstream_get_extensions, release r2168: `nim c -r
## src/plugins/gameaudio/vgm.nim` tells what changed after a new pin), without its "common"
## ones FFmpeg plays (wav, ogg, mp3...), the ones another of the player's
## formats has (tracker modules: ams, dbm, imf, med, nst, stm, stx; .aud,
## Westwood's; .idx, VobSub subtitles; asf, ogv: VgmOthersExtensions) and
## VgmVideoExtensions.
##
## They're the Game Audio plugin's decoder's (vgm.gameDecoder): turned off,
## the player leaves these files to FFmpeg and gathers none of them
## (decoders).

const VgmOthersExtensions* = [
  ## vgmstream's, but another of the player's formats.
  "ams", "dbm", "imf", "med", "nst", "stm", "stx", "aud", "idx", "asf", "ogv"]

const VgmVideoExtensions* = [
  ## Videos mpv plays, picture and all (FFmpeg reads them): vgmstream would
  ## play their sound alone.
  "bik", "bk2", "smk", "thp", "xmv", "tgv", "tgq", "vp6", "vid"]

const VgmExtensions* = [
  "11k", "208", "2dx", "2dx9", "3do", "3ds", "4", "8", "800", "9tav", "a3c", "aa3", "aaf",
  "aax", "abc", "abk", "acb", "acm", "acx", "ad", "adc", "adm", "adm2", "adp", "adpcm",
  "adpcmx", "ads", "adw", "adx", "afc", "afs2", "agsc", "ahx", "ahv", "ai", "aifc", "aix",
  "akb", "al", "al2", "amb", "amx", "an2", "ao", "ap", "apc", "apm", "as4", "asbin", "asd",
  "asr", "ast", "at3", "at9", "at9psv", "atsl", "atsl3", "atsl4", "atslx", "atx", "audio",
  "audio_data", "audiopkg", "aus", "awa", "awb", "awc", "awd", "awx", "b1s", "baa", "baf",
  "bao", "baka", "bank", "bar", "bcstm", "bcwav", "bcv", "bdm", "bfstm", "bfwav", "bg00", "bgm",
  "bgw", "bigrp", "bika", "binka", "bkh", "bkr", "blk", "bms", "bnk", "bnm", "bns", "bnsf",
  "bo2", "brstm", "brstmspm", "brwav", "brwsd", "bsnd", "btsnd", "bvg", "bwav", "bx", "cads",
  "caf", "cat", "cbd2", "cbx", "cd", "cfn", "chd", "chk", "ckb", "ckd", "cks", "cnk", "cpk",
  "cps", "crd", "csa", "csb", "csmp", "cvs", "cwav", "cwv", "cxb", "cxk", "cxs", "d2", "da",
  "data", "dax", "dct", "dcs", "ddsp", "de2", "dec", "dic", "diva", "dmsg", "drm", "ds2", "dsb",
  "dsf", "dsp", "dspw", "dtk", "dty", "dvi", "dyx", "e4x", "eam", "eas", "eda", "emff", "enm",
  "eno", "ens", "esf", "exa", "ezw", "fag", "fda", "fil", "fish", "flx", "fsb", "fsv", "fwav",
  "fwse", "g1l", "gbts", "gca", "gcm", "gcub", "gcw", "ged", "gen", "genh", "gin", "gmd", "gms",
  "grn", "gsf", "gsp", "gtd", "gwb", "gwm", "h4m", "hab", "hbd", "hca", "hd", "hd2", "hd3",
  "hdr", "hdt", "his", "hps", "hsf", "hvqm", "hwx", "hx2", "hx3", "hxc", "hxd", "hxg", "hxx",
  "hwas", "hwb", "hwd", "iab", "iadp", "iap", "idmsf", "idsp", "idvi", "idwav", "idxma", "ifs",
  "ikm", "ild", "ilf", "ilv", "ima", "imc", "imx", "int", "is14", "isb", "isd", "ish", "isws",
  "itl", "ivaud", "ivag", "ivb", "ivs", "ixa", "joe", "jstm", "k2sb", "ka1a", "kat", "kces",
  "kcey", "km9", "kma", "kmx", "kovs", "kno", "kns", "koe", "kraw", "ktac", "ktsl2asbin",
  "ktss", "kvs", "kwa", "l", "l00", "laac", "ladpcm", "laif", "laiff", "laifc", "lac3", "lasf",
  "lbin", "ldat", "ldt", "lep", "lflac", "lin", "lm0", "lm1", "lm2", "lm3", "lm4", "lm5", "lm6",
  "lm7", "lmp2", "lmp3", "lmp4", "lmpc", "logg", "lopus", "lp", "lpcm", "lpk", "lps", "lrmh",
  "lse", "lsf", "lstm", "lwav", "lwd", "lwma", "mab", "mad", "map", "mc3", "mca", "mcadpcm",
  "mcg", "mds", "mdsp", "mhk", "mjh", "mi4", "mib", "mic", "mio", "mogg", "mon", "move",
  "mpdsp", "mpds", "mpf", "mps", "ms", "msa", "msb", "msh", "msd", "mse", "msenc", "msf", "mss",
  "msv", "msvp", "msx", "mta", "mta2", "mtaf", "mtt", "mul", "mups", "mus", "musc", "musx",
  "mvb", "mwa", "mwv", "myspd", "n64", "naac", "nds", "ndp", "nlsd", "no", "nop", "nps", "npsf",
  "nsa", "nsopus", "nfx", "nub", "nub2", "nusnub", "nus3audio", "nus3bank", "nwa", "nwav",
  "nxa", "nxms", "nxse", "nxopus", "oga", "ogg_", "ogl", "ogs", "oma", "omu", "oor", "opu",
  "opusnsw", "opusnx", "opusx", "oto", "ovb", "owp", "p04", "p08", "p16", "p1d", "p2a", "p2bt",
  "p3d", "paf", "past", "patch3audio", "pcm", "pdt", "phd", "pk", "pona", "pos", "ps3",
  "ps3audio", "psb", "psf", "psh", "psn", "pth", "pwb", "qwv", "r", "rac", "rad", "rak", "ras",
  "raw", "rda", "res", "rkv", "rof", "rpgmvo", "rrds", "rsd", "rsf", "rsm", "rsnd", "rsoundast",
  "rsoundsnd", "rsp", "rstm", "rvw", "rvws", "rwar", "rwav", "rws", "rwsd", "rwx", "rxx", "s14",
  "s3s", "s3v", "sab", "sad", "saf", "sag", "sam", "sap", "sb0", "sb1", "sb2", "sb3", "sb4",
  "sb5", "sb6", "sb7", "sbk", "sbin", "sbr", "sbv", "sig", "slb", "sm0", "sm1", "sm2", "sm3",
  "sm4", "sm5", "sm6", "sm7", "sc", "scd", "sch", "sd9", "sdd", "sdl", "sdp", "sdf", "sdt",
  "sdx", "se", "se3", "seb", "sed", "seg", "sem", "sf0", "sfa", "sfl", "sfs", "sfx", "sgb",
  "sgd", "sgt", "shaa", "shsa", "skx", "slb", "sli", "smh", "smp", "smv", "sn0", "snb", "snd",
  "snds", "sng", "sngw", "snr", "sns", "snu", "snz", "sod", "sounds", "son", "spc", "sph",
  "spt", "spk", "spm", "sps", "spsd", "spsis14", "spsis22", "spw", "srcd", "sre", "srsa", "ss2",
  "ssd", "ssf", "ssm", "ssp", "sspr", "sss", "ste", "ster", "sth", "str", "stream", "strm",
  "sts", "stv", "sts_cp3", "svag", "svs", "svg", "sw", "sw2", "swag", "swar", "swav", "swd",
  "switch", "switch_audio", "sx", "sxd", "sxd2", "sxd3", "szd", "szd1", "szd3", "tad", "tmx",
  "tra", "trk", "trs", "tsdse3", "tsdse4", "tun", "txth", "txtp", "u0", "ue4opus", "ueopus",
  "ueba", "ulw", "um3", "usm", "utk", "uv", "v", "v0", "va3", "vab", "vag", "vai", "vam", "vas",
  "vb", "vbk", "vbx", "vca", "vcb", "vds", "vdm", "vgi", "vgm", "vgs", "vgv", "vh", "vig",
  "vis", "vm4", "vms", "vmu", "voi", "vpk", "vs", "vsf", "vsv", "vxn", "w", "waa", "wac", "wad",
  "waf", "wam", "was", "wavc", "wave", "wavebatch", "wavm", "wavx", "wax", "way", "wb", "wb2",
  "wbd", "wbk", "wd", "wem", "wiive", "wic", "wip", "wlv", "wmw", "wp2", "wpd", "wsd", "wsi",
  "wst", "wua", "wv2", "wv6", "wvd", "wve", "wvp", "wvs", "wvx", "wxh", "wxv", "x", "x360audio",
  "xa", "xa2", "xa30", "xai", "xag", "xau", "xav", "xb", "xbw", "xhd", "xen", "xma", "xma2",
  "xms", "xmu", "xnb", "xsh", "xsf", "xsnd", "xst", "xse", "xsew", "xss", "xvag", "xwav", "xwb",
  "xmd", "xopus", "xps", "xwc", "xwm", "xwma", "xws", "xwv", "ydsp", "ymf", "zic", "zsd", "zsm",
  "zss", "zwv", "vgmstream"]

const VgmNoScanExtensions* = [
  ## Played when opened, but left out when a folder's files are gathered:
  ## names other files use too (images, ROMs, disc images, documents, text,
  ## headers and sidecars such as .txth, .pos and .sli, raw data).
  "4", "8", "l", "r", "v", "w", "x", "3ds", "ai", "abc", "audio", "bms", "cat", "cd", "chd",
  "chk", "data", "dic", "dvi", "gcm", "hd", "hdr", "int", "map", "ms", "n64", "nds", "no",
  "pcm", "pk", "pos", "ps3", "raw", "res", "sig", "sli", "svg", "txth", "vb", "wad", "xnb"]

const UsualExtensions* = [
  ## The common game audio types: Options > Formats offers them without
  ## Show all types on Windows (the desktop's MIME database has none of them).
  "adx", "hca", "brstm", "bcstm", "bfstm", "bwav", "dsp", "at3", "at9", "fsb", "wem",
  "xwb", "awb", "acb", "xma", "msf", "vag", "ads", "nus3audio", "lopus", "txtp"]

static:
  for e in UsualExtensions: doAssert e in VgmExtensions and e notin VgmNoScanExtensions, e
