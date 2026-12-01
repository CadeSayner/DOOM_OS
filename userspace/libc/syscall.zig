const std = @import("std");

pub export var errno: c_int = 0;

pub export fn syscall(number: u32, arg1: u32, arg2: u32, arg3: u32) i32 {
    return asm volatile ("int $0x80"
        : [result] "={eax}" (-> i32),
        : [number] "{eax}" (number),
          [arg1] "{ebx}" (arg1),
          [arg2] "{ecx}" (arg2),
          [arg3] "{edx}" (arg3),
        : .{ .memory = true, .cc = true });
}

fn checked(result: i32) i32 {
    if (result < 0) {
        errno = -result;
        return -1;
    }
    return result;
}

pub export fn open(path: [*:0]const u8, flags: c_int, ...) c_int {
    return checked(syscall(2, @intFromPtr(path), @bitCast(flags), 0));
}

pub export fn read(fd: c_int, buf: [*]u8, count: usize) isize {
    return checked(syscall(0, @bitCast(fd), @intFromPtr(buf), count));
}

pub export fn write(fd: c_int, buf: [*]const u8, count: usize) isize {
    return checked(syscall(1, @bitCast(fd), @intFromPtr(buf), count));
}

pub export fn close(fd: c_int) c_int {
    return checked(syscall(3, @bitCast(fd), 0, 0));
}

pub export fn poll(fds: ?[*]u8, count: u32, timeout: c_int) c_int {
    return checked(syscall(7, @intFromPtr(fds), count, @bitCast(timeout)));
}

pub export fn lseek(fd: c_int, offset: i32, whence: c_int) i32 {
    return checked(syscall(8, @bitCast(fd), @bitCast(offset), @bitCast(whence)));
}

pub export fn execve(path: [*:0]const u8, argv: ?[*:null]const ?[*:0]const u8, envp: ?[*:null]const ?[*:0]const u8) c_int {
    return checked(syscall(11, @intFromPtr(path), @intFromPtr(argv), @intFromPtr(envp)));
}

pub export fn socket() c_int {
    return checked(syscall(50, 0, 0, 0));
}

pub export fn bind(fd: c_int, address: [*]const u8, length: usize) c_int {
    return checked(syscall(51, @bitCast(fd), @intFromPtr(address), length));
}

pub export fn listen(fd: c_int) c_int {
    return checked(syscall(52, @bitCast(fd), 0, 0));
}

pub export fn accept(fd: c_int) c_int {
    return checked(syscall(53, @bitCast(fd), 0, 0));
}

pub export fn connect(fd: c_int, address: [*]const u8, length: usize) c_int {
    return checked(syscall(54, @bitCast(fd), @intFromPtr(address), length));
}

pub export fn read_full(fd: c_int, buf: ?[*]u8, count: usize) isize {
    if (count == 0) return 0;
    if (count > std.math.maxInt(isize)) {
        errno = 22;
        return -1;
    }
    const ptr = buf orelse {
        errno = 14;
        return -1;
    };
    return readFullWith(fd, ptr[0..count], read);
}

fn readFullWith(fd: c_int, buf: []u8, reader: anytype) isize {
    var total: usize = 0;
    while (total < buf.len) {
        const n = reader(fd, buf.ptr + total, buf.len - total);
        if (n < 0) return -1;
        if (n == 0) break; // this is because once we start reading 0 bytes then its joe over
        total += @intCast(n);
    }
    return @intCast(total);
}

pub export fn brk(addr: ?*anyopaque) i32 {
    return syscall(45, @intFromPtr(addr), 0, 0);
}

pub export fn map_linear_framebuffer() ?*anyopaque {
    const result = syscall(42, 0, 0, 0);
    if (result >= -4095 and result < 0) {
        errno = -result;
        return null;
    }
    return @ptrFromInt(@as(u32, @bitCast(result)));
}

pub export fn sys_get_proc_uptime() u32 {
    return @bitCast(syscall(12, 0, 0, 0));
}

pub export fn sleep(ms: u32) void {
    _ = sys_sleep(ms);
}

pub export fn sys_sleep(ms: u32) c_int {
    return checked(syscall(13, ms, 0, 0));
}

pub export fn exit(code: c_int) noreturn {
    _ = syscall(40, @bitCast(code), 0, 0);
    while (true) asm volatile ("pause");
}

test "read full retries short reads and reports EOF or errors" {
    const Reader = struct {
        var calls: usize = 0;
        var fail: bool = false;
        fn readChunk(_: c_int, buf: [*]u8, len: usize) isize {
            calls += 1;
            if (calls == 3) return if (fail) -1 else 0;
            const n = @min(len, 2);
            @memset(buf[0..n], @intCast(calls));
            return @intCast(n);
        }
    };
    var buf: [5]u8 = undefined;
    Reader.calls = 0;
    try std.testing.expectEqual(@as(isize, 4), readFullWith(1, buf[0..4], Reader.readChunk));
    try std.testing.expectEqual(@as(usize, 2), Reader.calls);
    Reader.calls = 0;
    try std.testing.expectEqual(@as(isize, 4), readFullWith(1, &buf, Reader.readChunk));
    try std.testing.expectEqualSlices(u8, &.{ 1, 1, 2, 2 }, buf[0..4]);
    Reader.calls = 0;
    Reader.fail = true;
    try std.testing.expectEqual(@as(isize, -1), readFullWith(1, &buf, Reader.readChunk));
    Reader.calls = 0;
    try std.testing.expectEqual(@as(isize, 0), readFullWith(1, buf[0..0], Reader.readChunk));
    try std.testing.expectEqual(@as(usize, 0), Reader.calls);
}

test "read full rejects counts that cannot fit in ssize_t" {
    errno = 0;
    try std.testing.expectEqual(@as(isize, -1), read_full(1, @ptrFromInt(1), @as(usize, std.math.maxInt(isize)) + 1));
    try std.testing.expectEqual(@as(c_int, 22), errno);
    try std.testing.expectEqual(@as(isize, 0), read_full(1, null, 0));
    try std.testing.expectEqual(@as(isize, -1), read_full(1, null, 1));
    try std.testing.expectEqual(@as(c_int, 14), errno);
}
