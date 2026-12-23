---
name: darling-debugging
description: Debug a program running inside Darling with lldb - install the known-working lldb build in the guest, run x86_64 and i386 programs under it in batch mode, read stop reasons and backtraces, diagnose failures of lldb itself (debugserver logs, strace), and recognise 32-bit Objective-C fragile instance-size corruption. Use when a guest program crashes, hangs or misbehaves and a backtrace or live inspection is needed.
---

# Debugging programs inside Darling

This skill builds on **darling-guest-testing**: building test programs (`guest-cc.sh`), Xvfb and Wayland sessions, the ground rules (`</dev/null`, `timeout -s KILL`, no piping `darling shell` output, no `rm` in the guest) and cleanup of leftovers. Read that first. The scripts here are in `scripts/`.

## 1. Install lldb in the guest
```
scripts/install-lldb.sh [<work dir>]
```
It downloads the maintainers' known-working build (https://darling-misc.s3.eu-central-1.amazonaws.com/lldb.tar.bz2), unpacks it on the host and copies it into the guest at `/usr/local/lldb`. It then prints `lldb-360.99.0`.

About this build:
- It's lldb 360.99 (Xcode 9 era), built from LLVM sources.
- **No arm64 support.** Every binary in the archive is x86_64, so lldb itself can't run on an arm64 Darling (an arm64 host), and it can't debug arm64 processes. It debugs x86_64 and i386 processes on an x86_64 Darling. On arm64 there is no known-working lldb yet; don't try to make this one work there.
- It needs a Darling with three fixes from November 2026. Without them:
  - `lldb --version` dies in dyld with a missing `__shared_weak_count::__add_shared` (libc++ legacy exports);
  - i386 programs fail with "Cannot mmap commpage: File exists" (mldr with ASLR disabled);
  - lldb hangs when the program exits (`wait4` on an attached process).
- Don't commit or redistribute the archive.
- Apple's Command Line Tools (`xcode-select --install`) are the fallback only if this build can't work. Newer lldb versions need macOS symbols Darling may lack.

## 2. Run a program under lldb
Write the lldb commands to a host file and run them in batch mode:
```
cat > cmds.lldb <<'X'
b main
run
bt
frame variable
next
continue
X
scripts/lldb-run.sh cmds.lldb out.txt /path/in/guest/program [args...]
```
- The program path is a guest path. Host files are visible under `/Volumes/SystemRoot`.
- Build test programs with debug info: `guest-cc.sh [-a i386] -o prog prog.c -g`. Options for `guest-cc.sh` itself come first; `-g` goes after the sources, with the other clang flags.
- For a GUI program, start Xvfb or sway first, and pass the display variables to the program with `settings set target.env-vars DISPLAY=:99` (or the Wayland variables) at the top of the commands file.
- Interactive use works too (`darling shell /usr/local/lldb/lldb <program>`), but batch runs leave a complete transcript and never block an agent.
- If a command hangs, `lldb-run.sh` kills the session after its timeout (`-t`, default 300 s). Kill leftover Darling processes afterwards.

Known to work on x86_64 and i386:
- breakpoints by name or line;
- `run`, `bt`, `frame variable`, `print`, `next`, `step`, `finish`, `continue`;
- `register read`;
- normal exit ("Process N exited with status = ...").

Crashes stop with the macOS stop reason:
- a null dereference shows `EXC_BAD_ACCESS (code=1, address=0x0)`;
- `abort()` shows `signal SIGABRT`.

Both come with a correct backtrace. Frame 0 of an abort is a syscall stub in libsystem_kernel, and there may be a duplicate `start` frame at the bottom.

Known limitations:
- **i386:** debugging i386 programs needs the host's `vm.mmap_min_addr` at 4096 or less, as any i386 program does (`sudo sysctl vm.mmap_min_addr=4096`). Restore the previous value afterwards.
- **External dSYM lookup:** it prints noise on each run; ignore it. This lldb version has no setting to turn it off.
- **"unable to attach":** an occasional failure on the first run right after killing leftover processes. Retry once.
- **abort exit status:** after `continue` from a SIGABRT, an x86_64 run may report exit status 0 instead of signal 6. The real parent can reap the process first.
- **Stop statuses:** an attached process's stop statuses (`wait4` with `WUNTRACED`) aren't reported. lldb doesn't need them; it uses Mach exceptions.

## 3. When lldb itself misbehaves
- **debugserver's view:** set `LLDB_DEBUGSERVER_LOG_FILE=<guest path>` in lldb's environment. The log shows attach, exception and `waitpid` results.
- **Host side:** `strace -f -p <pid>` on the host process of `debugserver` or of the target shows failing syscalls, for example `wait4(...) = -1 ECHILD`. Find PIDs with `ps` on the host; guest processes are host processes.
- **An external debugserver** separates the two halves:
  1. `darling shell /usr/local/lldb/debugserver 127.0.0.1:12345 <program>`
  2. In lldb: `platform select remote-macosx`, then `process connect connect://127.0.0.1:12345`.
- **Where fixes belong:**
  - `task_for_pid`, tracer bookkeeping: darlingserver;
  - `ptrace` and `wait4` emulation, exception delivery, execve: darling-xnu;
  - process start-up and address layout: mldr in the darling repo;
  - missing symbols at lldb start-up: the library that should export them.

  Fix the general behaviour, never something lldb-specific.

### darlingserver's log
When the whole container stops, or a program hangs in a system call and lldb shows nothing useful, look at the server's log on the host: `<prefix>/private/var/log/dserver.log`.
- **Look before you run `darling shutdown`,** which ends the server with SIGKILL and leaves no line. In other cases the server writes a line when it ends: the exit status, or the signal and, if a process sent it, the sender. A crash also has a backtrace. If programs froze and there is no such line, check with `ps` whether `darlingserver` is still running. If it is, it may hang. If it is gone, it was probably killed with SIGKILL, and the kernel's log (`journalctl -k`) shows whether that was the OOM killer. A server that fails while starting reports it on the terminal instead.
- `DSERVER_LOG_LEVEL` sets what is logged: `error` (the default), `warn`, `info` or `debug`. Any other value counts as `error`. The server reads it when it starts. To reproduce a problem with more logging, read the existing log, then run `darling shutdown` and set the level on the command that starts the container:
  ```
  darling shutdown
  DSERVER_LOG_LEVEL=debug timeout -s KILL 120 darling shell <program> </dev/null > out.txt 2>&1
  ```
- The log is appended to. Note its size before the run, so that you read only the new lines.

### Before you share a log
Programs run with `darling shell` get the environment of the shell that started `darling`, except for a few variables such as `PATH`, `HOME` and `LD_PRELOAD`. Access tokens in your environment are therefore visible to the guest, and end up in the output of any program that prints its environment. Check a log for them, and for user names and host paths, before you attach it to an issue.

To keep most of them out, start the program with `DARLING_CLEAN_ENV=1`:
```
DARLING_CLEAN_ENV=1 timeout -s KILL 120 darling shell <program> </dev/null > out.txt 2>&1
```
Of your variables, the guest then gets mainly the terminal, locale, user, display, sound and GPU ones, and all that start with `DARLING_` or `XDG_`. `darling --help` describes it; a launcher that doesn't list it there ignores the variable. After updating Darling, run `darling shutdown` once, because a container started by an older version ignores part of it. To pass something else, use `darling shell env NAME=value <program>`. Applications started through launchd (`open`) are not covered. Still check the log: a token in one of the variables that are kept gets through, and so do user names and host paths.

## 4. Heap corruption in 32-bit Objective-C apps
32-bit apps use the legacy (fragile) Objective-C ABI, where a subclass's ivar offsets are fixed at compile time against Apple's superclass size. If one of Darling's classes is larger than Apple's, the app's subclass corrupts the heap. Symptoms: garbage `isa` values in `objc_msgSend`, messages to objects that hold text, `unrecognized selector` on the wrong class, and faults that move from run to run.

Darling's AppKit keeps Apple's sizes. Other frameworks whose classes apps subclass may not. Run the program with `OBJC_DEBUG_FRAGILE_SUPERCLASSES=YES` and the runtime names any subclass that overlaps its superclass.

## 5. Clean up
- Restore `vm.mmap_min_addr` if you changed it.
- Kill leftover Darling processes (`leftovers.sh` from darling-guest-testing) and delete `/tmp/core.*`.
- `/usr/local/lldb` can stay installed in the prefix.
