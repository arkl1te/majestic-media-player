## Files moved to the desktop's trash, as its file manager would move them:
## on Linux through gio (GLib's, which Dolphin and Nautilus read alike, the
## freedesktop.org trash), else KDE's kioclient, else trash-cli; on Windows
## through the shell, to the Recycle Bin.
##
## Linux runs the tool as a process of its own (a dead network share could
## keep it waiting), polled; Windows moves them at once. Either way, what
## went is told by what's no longer on disk.

import std/[os, osproc, sequtils, strutils, streams]

type
  TrashJob* = ref object
    ## Files being moved to the trash (poll).
    files*: seq[string]   ## asked for
    gone*: seq[string]    ## once finished: those moved
    left*: seq[string]    ## and those still there
    error*: string        ## why some stayed, when known
    p: Process
    done: bool
    reported: bool

when defined(windows):
  type SHFILEOPSTRUCTW {.pure.} = object
    hwnd: pointer
    wFunc: uint32
    pFrom: ptr Utf16Char
    pTo: ptr Utf16Char
    fFlags: uint16
    fAnyOperationsAborted: int32
    hNameMappings: pointer
    lpszProgressTitle: ptr Utf16Char

  proc SHFileOperationW(op: ptr SHFILEOPSTRUCTW): int32 {.stdcall, importc, dynlib: "shell32".}

  const
    FO_DELETE = 3'u32
    FOF_SILENT = 0x0004'u16           # no progress window
    FOF_NOCONFIRMATION = 0x0010'u16   # the player asked already
    FOF_ALLOWUNDO = 0x0040'u16        # to the Recycle Bin
    FOF_NOERRORUI = 0x0400'u16
    FOF_WANTNUKEWARNING = 0x4000'u16  # asks before deleting one the Recycle Bin can't take

  proc shellTrash(files: seq[string]): string =
    ## The shell's FO_DELETE with undo: "" or its error code.
    var list = newWideCString(files.mapIt(it.absolutePath).join("\0") & "\0")
    var op = SHFILEOPSTRUCTW(wFunc: FO_DELETE, pFrom: cast[ptr Utf16Char](list[0].addr),
      fFlags: FOF_SILENT or FOF_NOCONFIRMATION or FOF_ALLOWUNDO or FOF_NOERRORUI or
        FOF_WANTNUKEWARNING)
    let r = SHFileOperationW(op.addr)
    if op.fAnyOperationsAborted != 0: "cancelled"
    elif r != 0: "the shell's error " & $r
    else: ""

else:
  proc trashCommand(files: seq[string]): tuple[cmd: string, args: seq[string]] =
    ## The first trash tool there: ("", @[]) for none.
    if findExe("gio").len > 0: return ("gio", @["trash", "--"] & files)
    for kio in ["kioclient6", "kioclient5", "kioclient"]:
      if findExe(kio).len > 0:
        return (kio, @["--noninteractive", "move"] & files & @["trash:/"])
    if findExe("trash-put").len > 0: return ("trash-put", @["--"] & files)

proc settle(j: TrashJob) =
  j.done = true
  for f in j.files:
    if fileExists(f) or symlinkExists(f): j.left.add f else: j.gone.add f

proc trashFiles*(files: seq[string]): TrashJob =
  ## Moves the files to the trash (poll).
  result = TrashJob(files: files.deduplicate)
  if result.files.len == 0:
    result.done = true
    return
  when defined(windows):
    result.error = shellTrash(result.files)
    result.settle()
  else:
    let (cmd, args) = trashCommand(result.files)
    if cmd.len == 0:
      result.error = "no trash tool found (gio, kioclient or trash-put)"
      result.settle()
      return
    try:
      result.p = startProcess(cmd, args = args, options = {poUsePath, poStdErrToStdOut, poDaemon})
    except OSError as e:
      result.error = cmd & " couldn't be run: " & e.msg
      result.settle()

proc running*(j: TrashJob): bool = j != nil and not j.reported

proc poll*(j: TrashJob): bool =
  ## True once, when it has finished: gone and left say how it went.
  if j == nil or j.reported: return false
  if not j.done:
    if j.p.running: return false
    let code = j.p.peekExitCode
    var said = ""
    try: said = j.p.outputStream.readAll except CatchableError: discard
    j.p.close()
    j.p = nil
    j.settle()
    if j.left.len > 0:
      let line = said.splitLines.filterIt(it.len > 0)
      j.error = if line.len > 0: line[^1] else: "the trash tool failed (exit " & $code & ")"
  j.reported = true
  true
