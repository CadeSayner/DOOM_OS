const std = @import("std");
const Abi = @import("abi.zig");
const Process = @import("../proc/process.zig");
const Context = @import("../context.zig");
const File = @import("../fs/vfs/vfs.zig").File;
const InterruptRegisters = @import("../arch/x86/idt.zig").InterruptRegisters;

const max_path_len = 256;
const max_transfer = std.math.maxInt(i32);

pub const OpenFlags = struct {
    pub const accmode: u32 = 0x0003;
    pub const rdonly: u32 = 0x0000;
    pub const wronly: u32 = 0x0001;
    pub const rdwr: u32 = 0x0002;

    pub const creat: u32 = 0x0040;
    pub const excl: u32 = 0x0080;
    pub const masterpty: u32 = 0x0100;
    pub const trunc: u32 = 0x0200;
    pub const append: u32 = 0x0400;
    pub const nonblock: u32 = 0x0800;
    pub const cloexec: u32 = 0x80000;

    pub inline fn has(flags: u32, flag: u32) bool {
        return (flags & flag) != 0;
    }

    pub inline fn accessMode(flags: u32) u32 {
        return flags & accmode;
    }
};

/// read(fd: ebx, buf: ecx, count: edx) -> bytes read | -errno
pub fn read(regs: *InterruptRegisters) i32 {
    const proc = Context.ctx.scheduler.executing_process orelse return -Abi.ESRCH;
    const file = proc.getFile(regs.ebx) orelse return -Abi.EBADF;
    const count = @min(regs.edx, max_transfer);
    if (count == 0) return 0;
    const buffer = proc.userBuffer(regs.ecx, count) orelse return -Abi.EFAULT;
    const n = file.read(buffer) catch |err| return Abi.errnoOf(err);
    return @intCast(n);
}

/// write(fd: ebx, buf: ecx, count: edx) -> bytes written | -errno
pub fn write(regs: *InterruptRegisters) i32 {
    const proc = Context.ctx.scheduler.executing_process orelse return -Abi.ESRCH;
    const count = @min(regs.edx, max_transfer);
    if (regs.ebx == 1 and proc.getFile(1) == null) {
        // Keep the debug-console fallback for processes without an assigned stdout.
        if (count == 0) return 0;
        const buffer = proc.userBuffer(regs.ecx, count) orelse return -Abi.EFAULT;
        std.log.info("{s}", .{buffer});
        return @intCast(count);
    }
    const file = proc.getFile(regs.ebx) orelse return -Abi.EBADF;
    if (count == 0) return 0;
    const buffer = proc.userBuffer(regs.ecx, count) orelse return -Abi.EFAULT;
    const n = file.write(buffer) catch |err| return Abi.errnoOf(err);
    return @intCast(n);
}

/// open(path: ebx) -> fd | -errno. Flags/mode are ignored, because I dont care really
pub fn open(regs: *InterruptRegisters) i32 {
    const proc = Context.ctx.scheduler.executing_process orelse return -Abi.ESRCH;
    var path = proc.userString(regs.ebx, max_path_len) orelse return -Abi.EFAULT;

    while (std.mem.startsWith(u8, path, "./")) path = path[2..];
    while (std.mem.startsWith(u8, path, "/")) path = path[1..];

    const flags: u32 = regs.ecx;
    const allocator = Context.ctx.allocator;

    const file = Context.ctx.vfs.open(path, flags, allocator) catch |err| return Abi.errnoOf(err);
    const fd = proc.addFile(file) orelse {
        file.close(allocator);
        return -Abi.EMFILE;
    };
    return @intCast(fd);
}

pub const Dirent = extern struct {
    name: [64]u8,
    name_len: u32,
    is_dir: bool,
};

/// getdents(path: ebx, buffer: ecx, byte_count: edx) -> bytes written | -errno
pub fn getDents(regs: *InterruptRegisters) i32 {
    const proc = Context.ctx.scheduler.executing_process orelse return -Abi.ESRCH;
    var path = proc.userString(regs.ebx, max_path_len) orelse return -Abi.EFAULT;
    const count: usize = @min(regs.edx, max_transfer);
    if (count == 0) return 0;
    if (count < @sizeOf(Dirent)) return -Abi.EINVAL;
    const buffer = proc.userBuffer(regs.ecx, @intCast(count)) orelse return -Abi.EFAULT;

    while (std.mem.startsWith(u8, path, "./")) path = path[2..];
    while (std.mem.startsWith(u8, path, "/")) path = path[1..];

    const directory = Context.ctx.vfs.obese_fs.lookupPath(path, Context.ctx.allocator) catch |err| return Abi.errnoOf(err);
    const entries = Context.ctx.vfs.obese_fs.getDents(directory, Context.ctx.allocator) catch |err| return Abi.errnoOf(err);
    defer Context.ctx.allocator.free(entries);

    var bytes_written: usize = 0;
    for (entries) |entry| {
        const name = entry.nameSlice();
        if (name.len > 64) return -Abi.ENAMETOOLONG;
        if (bytes_written + @sizeOf(Dirent) > buffer.len) {
            if (bytes_written == 0) return -Abi.EINVAL;
            return @intCast(bytes_written);
        }

        var dirent: Dirent = undefined;
        const dirent_bytes = std.mem.asBytes(&dirent);
        @memset(dirent_bytes, 0);
        @memcpy(dirent.name[0..name.len], name);
        dirent.name_len = @intCast(name.len);
        dirent.is_dir = entry.isDir();
        @memcpy(buffer[bytes_written..][0..@sizeOf(Dirent)], dirent_bytes);
        bytes_written += @sizeOf(Dirent);
    }

    var paths = Context.ctx.vfs.ls(Context.ctx.allocator) catch |err| return Abi.errnoOf(err);
    defer paths.deinit(Context.ctx.allocator);
    for (paths.items) |candidate_path| {
        const inode = Context.ctx.vfs.lookup(candidate_path) orelse continue;
        if (inode.kind != .device) continue;
        const candidate = std.mem.sliceTo(candidate_path, 0);
        const rest = if (path.len == 0) candidate else blk: {
            if (candidate.len <= path.len or
                !std.mem.eql(u8, candidate[0..path.len], path) or
                candidate[path.len] != '/')
            {
                continue;
            }
            break :blk candidate[path.len + 1 ..];
        };
        var components = std.mem.splitScalar(u8, rest, '/');
        const name = components.first();
        if (name.len == 0 or name.len > 64) continue;

        var duplicate = false;
        for (entries) |entry| {
            if (std.mem.eql(u8, entry.nameSlice(), name)) {
                duplicate = true;
                break;
            }
        }
        if (duplicate) continue;
        const is_dir = std.mem.indexOfScalar(u8, rest, '/') != null;
        if (bytes_written + @sizeOf(Dirent) > buffer.len) {
            if (bytes_written == 0) return -Abi.EINVAL;
            return @intCast(bytes_written);
        }

        var dirent: Dirent = undefined;
        const dirent_bytes = std.mem.asBytes(&dirent);
        @memset(dirent_bytes, 0);
        @memcpy(dirent.name[0..name.len], name);
        dirent.name_len = @intCast(name.len);
        dirent.is_dir = is_dir;
        @memcpy(buffer[bytes_written..][0..@sizeOf(Dirent)], dirent_bytes);
        bytes_written += @sizeOf(Dirent);
    }

    return @intCast(bytes_written);
}

/// close(fd: ebx) -> 0 | -errno
pub fn close(regs: *InterruptRegisters) i32 {
    const proc = Context.ctx.scheduler.executing_process orelse return -Abi.ESRCH;
    proc.closeFile(regs.ebx) catch |err| return Abi.errnoOf(err);
    return 0;
}

/// lseek(fd: ebx, offset: ecx, whence: edx) -> new position | -errno
pub fn lseek(regs: *InterruptRegisters) i32 {
    const proc = Context.ctx.scheduler.executing_process orelse return -Abi.ESRCH;
    const file = proc.getFile(regs.ebx) orelse return -Abi.EBADF;
    const whence: File.Whence = switch (regs.edx) {
        0 => .set,
        1 => .cur,
        2 => .end,
        else => return -Abi.EINVAL,
    };
    const position = file.seek(@bitCast(regs.ecx), whence) catch |err| return Abi.errnoOf(err);
    return @intCast(position);
}
