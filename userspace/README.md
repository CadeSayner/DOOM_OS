# User programs

Run `zig build` from the repository root. The root `build.zig` coordinates
`kernel_build.zig` and `userspace_build.zig`; the latter builds the static Zig
libc, Doom, user programs, and the files staged for OBESE64. Executables and
`kernel.bin` go in `zig-out/bin/`, and `libdoomc.a` goes in `zig-out/lib/`.
The OBESE64 image contains the programs, the existing `doom1.wad`, and the
contents of `userspace/gfxlib/assets/` in its root. `zig build mkdrive`
recreates `drive.img` from those files and overwrites the existing image;
normal `run` and `debug` builds preserve it. The original boot tar is not
modified.

The build produces `doom.elf`, `doom-left.elf`, and `doom-right.elf`, but no
longer builds the 21 grid variants. Existing files in `zig-out` are not
automatically removed when a build target disappears; `zig build clean`
removes the build output, cache, and `DOOMOS.iso`.

The kernel currently starts `wm_server.elf` and `wm_client_example.elf`. The
build accepts `-Dprogram`, but the current startup code does not use it.
`zig build iso` creates `DOOMOS.iso`; `zig build run` builds it and starts
QEMU, and `zig build debug` starts QEMU paused for GDB.
Both QEMU commands provide 896 MiB of RAM. The frame allocator uses only
GRUB-reported usable RAM after the kernel image, below the kernel's 960 MiB direct
mapping limit; it still panics if it runs out of frames.

To add a program, create `userspace/<name>/main.zig` or `main.c` and rebuild.
The directory name becomes `<name>.elf`; use letters, digits, hyphens, and
underscores. A directory cannot contain both entry files. Zig programs export
a C-callable `main` returning `c_int`, as in `hello/main.zig`. The startup
code supplies a placeholder `argv[0]` rather than command-line arguments.
The taskbar launches Doom, Termy48, Terminal, and Calculator from separate
buttons. Taskbar entries are configured in `wm_server/window_manager.zig` with
an executable name and either an icon path or a generated icon. Put image icons
in `gfxlib/assets/` as 32-bit top-down BMPs; the userspace build packages that
directory into the OBESE64 disk image.
The calculator keypad supports mouse clicks as well as keyboard input.
Terminal starts `shell.elf` with `execve`; the shell currently reads stdin one
line at a time and leaves command handling as a stub.

The socket client and server are built into the OBESE64 disk image but are not
currently started by the kernel. When started together, the client waits for the
server, sends a message and closes its connection; the server reads until EOF.

## Graphics library

The build produces `zig-out/lib/libgfxlib.a` and makes the
module available as `@import("gfxlib")` to Zig user programs and the
window-manager client. The module can import `doom_os`; it has no C API.
The OBESE64 disk image includes `font8x8.bin`, a 1,024-byte raw bitmap font
(128 ASCII glyphs, eight rows per glyph, most-significant bit first). It is converted
from Daniel Hepper's public-domain
[font8x8_basic](https://github.com/dhepper/font8x8), based on the public-domain
IBM VGA font.

The OBESE64 disk image also includes `terminal8x16.bin`, a 2,048-byte font
containing printable ASCII glyphs and blank control slots. It is an 8×16 ASCII subset
converted from [Terminus Font](https://terminus-font.sourceforge.net/) 4.49,
copyright Dimitar Toshkov Zhekov, under the SIL Open Font License 1.1.
The accompanying `terminal-font.OFL.txt` contains the copyright and license.
`gfx_test` reads this font and draws text over its test pattern. BitmapFont
stores each row most-significant bit first, with rows padded to whole bytes.

## Window-manager libraries

The window-manager protocol and initial client/server implementation live in:

```
userspace/wm_proto/root.zig          shared protocol entry point
userspace/wm_proto/common.zig        shared message header and byte helpers
userspace/wm_proto/requests.zig      client-to-server messages and request kinds
userspace/wm_proto/events.zig        server-to-client messages and event kinds
userspace/wm_client/root.zig         client implementation and exports
userspace/wm_client/include/*.h      C client API
userspace/wm_server/main.zig        server program
```

The client sends a header followed by the request payload. On the 32-bit
little-endian x86 target, the header contains a 16-bit kind, a zeroed 16-bit
reserved field, and a 32-bit payload length. Request and event kinds are
separate enums; each request payload declares its request kind. The server
currently logs create-window requests but does not yet create windows.

When `wm_proto/root.zig` exists, Zig user programs and the client can import
it as `@import("wm_proto")`. It is a Zig module, not a separate binary library:
types alone do not need linking. When `wm_client/root.zig` exists, the build
also creates `zig-out/lib/libwm_client.a`. Zig user programs can import its
module as `@import("wm_client")`; C user programs automatically link the
archive. The client can import `doom_os` and, when present, `wm_proto`.
Header files in the two `include` directories are made available to user
programs and installed in `zig-out/include/`. Create `wm_server/main.zig` and
the normal program discovery adds `wm_server.elf` to the OBESE64 disk image.

For example, a client function can be declared `pub export fn` in Zig and
declared with a matching prototype in a C header. A Zig consumer can import
the module and call its `pub` declarations directly; a C consumer includes
the header and links the archive. Zig code using C declarations via
`@cImport` or `extern fn` instead of importing the Zig module also needs the
archive linked explicitly with `user_exe.root_module.linkLibrary(client)` in
the userspace build. The archive is built for this OS's 32-bit freestanding
x86 target, not for arbitrary hosted C or Zig programs.

`export fn` uses the target's C calling convention by default, so an explicit
`callconv(.c)` is optional on these exported functions. `pub` exposes a Zig
declaration to Zig imports; `export` creates a linker-visible symbol. Neither
creates a C header. Match the parameter and return types to the C prototype;
use C-compatible types and `extern struct` for shared structs, not ordinary
Zig structs, slices, or error unions at the C boundary.

Maintain matching definitions in the Zig module and C header (or choose one
authoritative representation and generate/import the other). Fixed-width
fields, layout, alignment, padding and endianness must agree. For communication
between separate processes, a shared C ABI alone is not IPC: define a message
format and transport, and do not send process-local pointers as message data.
The kernel and userspace still need whatever IPC mechanism that transport uses.

## Runtime limitations

Import `doom_os` and pass `doom_os.allocator` to Zig containers and formatting
functions. It is a `std.mem.Allocator` backed by this project's `malloc`/`free`,
including support for over-aligned allocations. Use `doom_os.writeAll(1, bytes)`
for output; writes use fd 1 when it has a file, otherwise they go to the serial
debug console. C programs can use the headers in `libc/include`.

To send `std.log` messages to stdout, configure each Zig program's root file:

```zig
const std = @import("std");
const os = @import("doom_os");

pub const std_options: std.Options = .{
    .log_level = .debug,
    .logFn = os.logFn,
};

// std.log.info("Loaded {d} items", .{count});
```

The logger includes the level and, for `std.log.scoped`, the scope. It allocates
each message, reports allocation failures on stdout, and exits if writing
fails. The kernel wraps each serial-console fallback write in its own info log.

## Syscalls and sockets

The C headers are installed in `zig-out/include/`. `sysio.h`, `sysproc.h`,
`sysmem.h`, and `syssocket.h` expose the kernel calls. Most return -1 and set
`errno` on failure. `syscall()` in `syscalls.h` instead returns the raw kernel
result. The existing `brk` uses the kernel ABI: `brk(NULL)` returns the
current break, and setting it returns 1 or a negative errno. `sleep` retains
its existing void interface; `sys_sleep` reports errors. `sys_get_proc_uptime`
returns a raw 32-bit millisecond counter, for which a negative errno cannot
always be distinguished from a valid counter value.

Socket calls are native to this kernel, not POSIX: `socket()` takes no
arguments, `listen(fd)` has no backlog, `accept(fd)` returns a new descriptor,
and `bind`/`connect` take a pointer and a byte length. Addresses are exact byte
strings, not `sockaddr` structures. The kernel requires `listen` before
`bind`. Socket reads block until data or peer closure; after buffered data is
drained, peer closure produces EOF. Writes block when the buffer is full and
fail with `EPIPE` if the peer has closed its reading end. A write interrupted
after transferring some bytes returns the partial count.

Zig programs can use `doom_os.Socket` instead of handling descriptors directly:

```zig
var socket = try doom_os.Socket.init();
try socket.connect("socket-demo");
try socket.writeAll("hello");
try socket.close();
```

For a server, call `listen()`, then `bind(address)`, and `accept()` to get a
separate connected `Socket`. Both sockets must be closed. `read()` and `write()`
may transfer fewer bytes than requested; `readFull()` reads until the buffer
is full or EOF, and `writeAll()` loops until complete or returns
`error.WriteFailed`. Socket values own their descriptors and must not be
copied; after `close()` succeeds, the value is invalid. The lower-level
descriptor functions remain available for polling and other uses.

Synchronization assumes the current single-CPU scheduler and process-local
descriptors; it is not an SMP or shared-descriptor implementation.

### Polling

C programs can include `poll.h` and call `poll(fds, nfds, timeout_ms)`.
It returns the number of entries with nonzero `revents`, zero on timeout,
or -1 with `errno` on error. A negative timeout waits indefinitely, zero
checks immediately, and a positive timeout is in milliseconds. Negative
descriptors are ignored; invalid descriptors receive `POLLNVAL`. `POLLERR`,
`POLLHUP`, and `POLLNVAL` are reported even when not requested. Up to 32
entries are supported; larger arrays fail with `EINVAL`.

Regular files are always readable and writable for polling purposes, including
at EOF (writes still fail on the read-only filesystem). Child processes started
by `execve` have the PTY slave on descriptors 0 and 1; input is made available
to the child a line at a time after Enter. Keyboard input is readable when an
event is queued. A listener is readable when a connection is
pending; connected sockets are readable for data or EOF, writable when buffer
space is available, and report hangup when the peer closes. An unconnected
socket reports `POLLERR`. `POLLPRI` is defined for compatibility but no current
file type reports it. The placeholder tty reports `POLLERR`.

Zig code uses slices and typed event flags:

```zig
var fds = [_]doom_os.PollFd{
    .{ .fd = client, .events = .{ .readable = true } },
};
_ = try doom_os.poll(&fds, null); // null means wait indefinitely
if (fds[0].revents.readable) {
    // Read from client.
}
```

`read_full(fd, buffer, count)` in `sysio.h` repeatedly calls `read` until
`count` bytes arrive or EOF occurs. It returns the number read (possibly
short on EOF), or -1 and `errno` on error. On error, any earlier bytes remain
in the buffer but their count is not returned. Counts greater than `SSIZE_MAX`
fail with `EINVAL`; a zero count returns zero without reading.

Zig programs can import `doom_os` for `open`, `read`, `readFull`, `write`,
`close`, `seek`, `execve`, `socket`, `bind`, `listen`, `accept`, `connect`,
`sleep`, `processUptime`, `programBreak`, `setProgramBreak`, `framebuffer`,
and `exit`. These use slices for buffers and addresses, sentinel-terminated
slices for paths, and error unions for syscalls that can report errors.
`readFull` has the same partial-EOF and error behavior as `read_full`.
`writeAll` remains available with its existing `error.WriteFailed` interface.
The kernel's `execve` starts another process and returns; it does not replace
the caller and ignores `argv` and `envp`. It opens the PTY slave twice and
assigns the child's descriptors 0 and 1 to separate handles for that same
slave, leaving the caller's descriptors unchanged.

### Framebuffer

`try doom_os.mapLinearFramebuffer()` returns a writable `[]volatile u32` of
32-bit direct-RGB pixels, including any padding at the end of each row. It
returns an error for other framebuffer formats. `try doom_os.framebufferInfo()`
reports the actual width, height, pitch in bytes, bit depth, framebuffer type
(Multiboot type 1 is direct RGB), and RGB channel positions and mask sizes.
The RGB channel fields are meaningful only for direct-RGB framebuffers.
Index a pixel at `(y * (info.pitch_bytes / 4)) + x`, not `y * width + x`.
The framebuffer is device memory and must not be freed. The older `framebuffer`
pointer wrapper and C `map_linear_framebuffer()` remain available; C code can
get the same metadata with `get_framebuffer_info()` in `sysmem.h`.

### Sharing a buffer

`getpid()` in `sysproc.h` returns the current process ID, or -1 on error.
`map_buffer(buffer, length, target_pid)` in `sysmem.h` maps writable user RAM
into a live target process, returning the address **in the target**, or NULL
and `errno` on error. Zig provides `try doom_os.getpid()` and
`try doom_os.mapBuffer(buffer, target_pid)`; the latter returns a `usize`
address, not a local pointer. Send the address and length to the target over
a socket; the target can then construct a slice in its own address space.

The mapping is writable in both processes and shares whole 4 KiB pages.
Unaligned buffers also expose the bytes before and after the buffer on their
first and last pages, so use dedicated page-aligned, page-sized allocations
when those surrounding bytes must remain private. Untouched lazy heap pages
are allocated and zeroed when shared. The physical display framebuffer is not
a supported source. There is currently no unmap call: keep the original
allocation alive and do not reuse it until the target process has exited.
The caller must coordinate access and the target's lifetime. Any process can
currently map into any live PID; there is no permission or isolation policy.
The target's shared mappings occupy `0x90000000`–`0xA0000000` and are released
with its address space. A full region, invalid range, zero length, and missing
PID fail rather than replacing an existing mapping.

The target is 32-bit freestanding x86. Pure Zig standard-library features such
as collections, formatting, and algorithms work, but hosted OS features such as
the standard filesystem, networking, threads, and process APIs do not
automatically work on this kernel. User programs are built in ReleaseFast
without SIMD. The libc is a small C-OS-compatible subset, not a complete ISO C
library: its formatter supports `%s`, `%c`, `%d`, `%i`, `%u`, `%x`, `%X`,
`%p`, and `%%`, with basic width and precision; unsupported formats fail.
The OBESE64 filesystem is read-only. Exiting a process returns control to the
kernel; some process resources, including user frames and page tables, are
not yet reclaimed.

Doom controls include WASD to move/turn, F or J to fire, and E, Space, or U
to use doors. Escape opens the menu. Start a new game from the menu rather
than the automatic demo.

Building requires Zig 0.16, NASM, `find`, and `tar`; ISO and run steps also
require `grub-mkrescue` and QEMU. Doom sources are distributed under their
included GPL license.
