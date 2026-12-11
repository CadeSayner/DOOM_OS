//! zig interfaces to the DOOM_OS user space abi...
const std = @import("std");

pub const Path = @import("path.zig");
pub const Socket = @import("socket.zig").Socket;

extern fn malloc(size: usize) ?*anyopaque;
extern fn free(ptr: ?*anyopaque) void;

const c = struct {
    extern var errno: c_int;
    extern fn syscall(number: u32, arg1: u32, arg2: u32, arg3: u32) i32;
    extern fn open(path: [*:0]const u8, flags: c_int, ...) c_int;
    extern fn read(fd: c_int, buffer: [*]u8, count: usize) isize;
    extern fn read_full(fd: c_int, buffer: [*]u8, count: usize) isize;
    extern fn write(fd: c_int, buffer: [*]const u8, count: usize) isize;
    extern fn close(fd: c_int) c_int;
    extern fn poll(fds: [*]PollFd, count: u32, timeout: c_int) c_int;
    extern fn lseek(fd: c_int, offset: i32, whence: c_int) i32;
    extern fn execve(path: [*:0]const u8, argv: ?[*:null]const ?[*:0]const u8, envp: ?[*:null]const ?[*:0]const u8) c_int;
    extern fn spawn(path: [*:0]const u8, argv: ?[*:null]const ?[*:0]const u8, envp: ?[*:null]const ?[*:0]const u8) c_int;
    extern fn waitpid(pid: u32) c_int;
    extern fn socket() c_int;
    extern fn bind(fd: c_int, address: [*]const u8, len: usize) c_int;
    extern fn listen(fd: c_int) c_int;
    extern fn accept(fd: c_int) c_int;
    extern fn connect(fd: c_int, address: [*]const u8, len: usize) c_int;
    extern fn sys_sleep(ms: u32) c_int;
    extern fn sys_get_proc_uptime() u32;
    extern fn sys_get_system_uptime() u32;
    extern fn getpid() c_int;
    extern fn map_buffer(buffer: [*]u8, length: usize, target_pid: u32) ?[*]u8;
    extern fn map_linear_framebuffer() ?*anyopaque;
    extern fn get_framebuffer_info(info: *FramebufferInfo) c_int;
    extern fn exit(code: c_int) noreturn;
};

pub const Fd = c_int;
pub const Error = error{
    FileNotFound,
    ProcessNotFound,
    BadFileDescriptor,
    OutOfMemory,
    BadAddress,
    NoDevice,
    IsDirectory,
    InvalidArgument,
    TooManyOpenFiles,
    InvalidSeek,
    BrokenPipe,
    NotImplemented,
    NotASocket,
    AddressInUse,
    AddressNotAvailable,
    NetworkDown,
    NetworkUnreachable,
    ConnectionAborted,
    ConnectionReset,
    NotConnected,
    ConnectionRefused,
    Unexpected,
    NameTooLong,
    UnsupportedFramebufferFormat,
};

fn errnoError(number: c_int) Error {
    return switch (number) {
        2 => error.FileNotFound,
        3 => error.ProcessNotFound,
        9 => error.BadFileDescriptor,
        12 => error.OutOfMemory,
        14 => error.BadAddress,
        19 => error.NoDevice,
        21 => error.IsDirectory,
        22 => error.InvalidArgument,
        24 => error.TooManyOpenFiles,
        29 => error.InvalidSeek,
        36 => error.NameTooLong,
        32 => error.BrokenPipe,
        38 => error.NotImplemented,
        88 => error.NotASocket,
        98 => error.AddressInUse,
        99 => error.AddressNotAvailable,
        100 => error.NetworkDown,
        101 => error.NetworkUnreachable,
        103 => error.ConnectionAborted,
        104 => error.ConnectionReset,
        107 => error.NotConnected,
        111 => error.ConnectionRefused,
        else => error.Unexpected,
    };
}

pub const OpenFlags = struct {
    pub const read_only: c_int = 0;
    pub const write_only: c_int = 1;
    pub const read_write: c_int = 2;
    pub const non_blocking: c_int = 0x0800;
    pub const masterpty: c_int = 0x0100;
};

pub const Whence = enum(c_int) { start = 0, current = 1, end = 2 };

pub const KeyEvent = extern struct {
    scan_code: u8,
    ascii: u8,
    pressed: u8,
    shift: u8,
    extended: u8,
};

pub const Dirent = extern struct {
    name: [64]u8,
    name_len: u32,
    is_dir: bool,
};

pub const MouseEvent = extern struct {
    dx: i16 align(1),
    dy: i16 align(1),
    x: u16 align(1),
    y: u16 align(1),
    left: bool,
    right: bool,
    middle: bool,
    absolute: bool,
};

pub const PollEvents = packed struct(u16) {
    readable: bool = false,
    priority: bool = false,
    writable: bool = false,
    error_condition: bool = false,
    hangup: bool = false,
    invalid: bool = false,
    reserved: u10 = 0,
};

pub const PollFd = extern struct {
    fd: Fd,
    events: PollEvents = .{},
    revents: PollEvents = .{},
};

/// null waits indefinitely; zero checks without waiting.
pub fn poll(fds: []PollFd, timeout_ms: ?u32) Error!usize {
    const timeout: c_int = if (timeout_ms) |ms| @intCast(ms) else -1;
    const result = c.poll(fds.ptr, fds.len, timeout);
    if (result < 0) return errnoError(c.errno);
    return @intCast(result);
}

pub fn open(path: []const u8, flags: c_int) Error!Fd {
    var buf: [256:0]u8 = undefined;
    if (path.len >= buf.len) return error.NameTooLong;

    @memcpy(buf[0..path.len], path);
    buf[path.len] = 0;

    const zpath: [:0]const u8 = buf[0..path.len :0];
    const fd = c.open(zpath.ptr, flags);
    if (fd < 0) return errnoError(c.errno);
    return fd;
}

/// Returns the immediate directory entries written into `buffer`.
pub fn getDents(path: []const u8, buffer: []Dirent) Error![]Dirent {
    var path_buffer: [256:0]u8 = undefined;
    if (path.len >= path_buffer.len) return error.NameTooLong;
    @memcpy(path_buffer[0..path.len], path);
    path_buffer[path.len] = 0;

    const byte_count = std.math.mul(usize, buffer.len, @sizeOf(Dirent)) catch return error.InvalidArgument;
    if (byte_count > std.math.maxInt(i32)) return error.InvalidArgument;

    const result = c.syscall(
        9,
        @intFromPtr(path_buffer[0..path.len :0].ptr),
        @intFromPtr(buffer.ptr),
        @intCast(byte_count),
    );
    if (result < 0) {
        c.errno = -result;
        return errnoError(c.errno);
    }
    const bytes_written: usize = @intCast(result);
    if (bytes_written > byte_count or bytes_written % @sizeOf(Dirent) != 0)
        return error.InvalidArgument;
    return buffer[0 .. bytes_written / @sizeOf(Dirent)];
}

pub fn read(fd: Fd, buffer: []u8) Error!usize {
    const n = c.read(fd, buffer.ptr, buffer.len);
    if (n < 0) return errnoError(c.errno);
    return @intCast(n);
}

/// Returns fewer bytes than requested only on EOF. On error, any bytes already
/// read remain in buffer, but their count is unavailable.
pub fn readFull(fd: Fd, buffer: []u8) Error!usize {
    const n = c.read_full(fd, buffer.ptr, buffer.len);
    if (n < 0) return errnoError(c.errno);
    return @intCast(n);
}

pub fn write(fd: Fd, bytes: []const u8) Error!usize {
    const n = c.write(fd, bytes.ptr, bytes.len);
    if (n < 0) return errnoError(c.errno);
    return @intCast(n);
}

fn writeStdout(bytes: []const u8) std.Io.Writer.Error!void {
    var written: usize = 0;
    while (written < bytes.len) {
        const count = write(1, bytes[written..]) catch return error.WriteFailed;
        if (count == 0) return error.WriteFailed;
        written += count;
    }
}

fn stdoutDrain(writer: *std.Io.Writer, data: []const []const u8, splat: usize) std.Io.Writer.Error!usize {
    try writeStdout(writer.buffered());
    writer.end = 0;

    var consumed: usize = 0;
    for (data[0 .. data.len - 1]) |bytes| {
        try writeStdout(bytes);
        consumed += bytes.len;
    }
    const last = data[data.len - 1];
    for (0..splat) |_| try writeStdout(last);
    consumed += last.len * splat;
    return consumed;
}

pub var stdout: std.Io.Writer = .{
    .vtable = &.{ .drain = stdoutDrain },
    .buffer = &.{},
};

pub fn close(fd: Fd) Error!void {
    if (c.close(fd) < 0) return errnoError(c.errno);
}

pub fn seek(fd: Fd, offset: i32, whence: Whence) Error!u32 {
    const position = c.lseek(fd, offset, @intFromEnum(whence));
    if (position < 0) return errnoError(c.errno);
    return @intCast(position);
}

pub fn execve(path: [:0]const u8, argv: ?[*:null]const ?[*:0]const u8, envp: ?[*:null]const ?[*:0]const u8) Error!void {
    if (c.execve(path.ptr, argv, envp) < 0) return errnoError(c.errno);
}

pub fn spawn(path: [:0]const u8, argv: ?[*:null]const ?[*:0]const u8, envp: ?[*:null]const ?[*:0]const u8) Error!u32 {
    const pid = c.spawn(path.ptr, argv, envp);
    if (pid < 0) return errnoError(c.errno);
    return @intCast(pid);
}

pub fn waitpid(pid: u32) Error!u32 {
    const exit_code = c.waitpid(pid);
    if (exit_code < 0) return errnoError(c.errno);
    return @intCast(exit_code);
}

pub fn socket() Error!Fd {
    const fd = c.socket();
    if (fd < 0) return errnoError(c.errno);
    return fd;
}

pub fn bind(fd: Fd, address: []const u8) Error!void {
    if (c.bind(fd, address.ptr, address.len) < 0) return errnoError(c.errno);
}

pub fn listen(fd: Fd) Error!void {
    if (c.listen(fd) < 0) return errnoError(c.errno);
}

pub fn accept(fd: Fd) Error!Fd {
    const accepted = c.accept(fd);
    if (accepted < 0) return errnoError(c.errno);
    return accepted;
}

pub fn connect(fd: Fd, address: []const u8) Error!void {
    if (c.connect(fd, address.ptr, address.len) < 0) return errnoError(c.errno);
}

pub fn sleep(ms: u32) Error!void {
    if (c.sys_sleep(ms) < 0) return errnoError(c.errno);
}

pub fn kill(pid: u32) Error!void {
    const result = c.syscall(55, pid, 0, 0);
    if (result < 0) {
        c.errno = -result;
        return errnoError(c.errno);
    }
}

pub fn processUptime() u32 {
    return c.sys_get_proc_uptime();
}

pub fn systemUptime() u32 {
    return c.sys_get_system_uptime();
}

pub fn getpid() Error!u32 {
    const pid = c.getpid();
    if (pid < 0) return errnoError(c.errno);
    return @intCast(pid);
}

/// Returns an address in the target process, not a local slice.
pub fn mapBuffer(buffer: []u8, target_pid: u32) Error!usize {
    const address = c.map_buffer(buffer.ptr, buffer.len, target_pid) orelse return errnoError(c.errno);
    return @intFromPtr(address);
}

pub fn programBreak() Error!usize {
    const result = c.syscall(45, 0, 0, 0);
    if (result < 0 and result >= -4095) return errnoError(-result);
    return @as(u32, @bitCast(result));
}

pub fn setProgramBreak(address: usize) Error!void {
    if (address == 0) return error.InvalidArgument;
    const result = c.syscall(45, address, 0, 0);
    if (result < 0) return errnoError(-result);
}

pub fn framebuffer() Error!*anyopaque {
    return c.map_linear_framebuffer() orelse return errnoError(c.errno);
}

pub const FramebufferInfo = extern struct {
    width: u32,
    height: u32,
    pitch_bytes: u32,
    bits_per_pixel: u8,
    framebuffer_type: u8,
    red_position: u8,
    red_mask_size: u8,
    green_position: u8,
    green_mask_size: u8,
    blue_position: u8,
    blue_mask_size: u8,
};

pub fn framebufferInfo() Error!FramebufferInfo {
    var info: FramebufferInfo = undefined;
    if (c.get_framebuffer_info(&info) < 0) return errnoError(c.errno);
    return info;
}

pub fn exit(code: c_int) noreturn {
    c.exit(code);
}

pub const allocator: std.mem.Allocator = .{
    .ptr = undefined,
    .vtable = &.{
        .alloc = alloc,
        .resize = resize,
        .remap = std.mem.Allocator.noRemap,
        .free = dealloc,
    },
};

fn alloc(_: *anyopaque, len: usize, alignment: std.mem.Alignment, _: usize) ?[*]u8 {
    const align_bytes = @max(alignment.toByteUnits(), @alignOf(usize));
    const extra = std.math.add(usize, align_bytes - 1, @sizeOf(usize)) catch return null;
    const total = std.math.add(usize, len, extra) catch return null;
    const raw = malloc(total) orelse return null;
    const start = std.math.add(usize, @intFromPtr(raw), @sizeOf(usize)) catch {
        free(raw);
        return null;
    };
    const end = std.math.add(usize, start, align_bytes - 1) catch {
        free(raw);
        return null;
    };
    const aligned = end & ~(align_bytes - 1);
    const header: *usize = @ptrFromInt(aligned - @sizeOf(usize));
    header.* = @intFromPtr(raw);
    return @ptrFromInt(aligned);
}

fn resize(_: *anyopaque, memory: []u8, _: std.mem.Alignment, new_len: usize, _: usize) bool {
    return new_len <= memory.len;
}

fn dealloc(_: *anyopaque, memory: []u8, _: std.mem.Alignment, _: usize) void {
    const header: *const usize = @ptrFromInt(@intFromPtr(memory.ptr) - @sizeOf(usize));
    free(@ptrFromInt(header.*));
}

pub fn writeAll(fd: c_int, bytes: []const u8) error{WriteFailed}!void {
    var written: usize = 0;
    while (written < bytes.len) {
        const n = write(fd, bytes[written..]) catch return error.WriteFailed;
        if (n == 0) return error.WriteFailed;
        written += n;
    }
}

pub fn logFn(
    comptime level: std.log.Level,
    comptime scope: @EnumLiteral(),
    comptime format: []const u8,
    args: anytype,
) void {
    const prefix = if (scope == .default) ": " else "(" ++ @tagName(scope) ++ "): ";
    const message = std.fmt.allocPrint(allocator, "[" ++ level.asText() ++ "]" ++ prefix ++ format ++ "\n", args) catch {
        writeAll(1, "[logging failed: out of memory]\n") catch exit(1);
        return;
    };
    defer allocator.free(message);
    writeAll(1, message) catch exit(1);
}

/// The returned pixels include any row padding. Use framebufferInfo for the stride.
pub fn mapLinearFramebuffer() Error![]u32 {
    const info = try framebufferInfo();
    if (info.bits_per_pixel != 32 or info.framebuffer_type != 1)
        return error.UnsupportedFramebufferFormat;
    if (info.width == 0 or info.height == 0 or info.pitch_bytes % @sizeOf(u32) != 0 or
        info.pitch_bytes / @sizeOf(u32) < info.width) return error.InvalidArgument;
    const count = std.math.mul(usize, info.pitch_bytes / @sizeOf(u32), info.height) catch return error.InvalidArgument;
    const address = try framebuffer();
    if (@intFromPtr(address) % @alignOf(u32) != 0) return error.UnsupportedFramebufferFormat;
    const pixels: [*]u32 = @ptrFromInt(@intFromPtr(address));
    return pixels[0..count];
}
