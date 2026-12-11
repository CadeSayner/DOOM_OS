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

pub export fn waitpid(pid: u32) c_int {
    return checked(syscall(56, pid, 0, 0));
}

pub export fn spawn(path: [*:0]const u8, argv: ?[*:null]const ?[*:0]const u8, envp: ?[*:null]const ?[*:0]const u8) c_int {
    return checked(syscall(57, @intFromPtr(path), @intFromPtr(argv), @intFromPtr(envp)));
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

pub export fn getpid() c_int {
    return checked(syscall(20, 0, 0, 0));
}

pub export fn map_buffer(buffer: ?*anyopaque, length: usize, target_pid: u32) ?*anyopaque {
    const result = syscall(46, @intFromPtr(buffer), length, target_pid);
    if (result >= -4095 and result < 0) {
        errno = -result;
        return null;
    }
    return @ptrFromInt(@as(u32, @bitCast(result)));
}

pub export fn map_linear_framebuffer() ?*anyopaque {
    const result = syscall(42, 0, 0, 0);
    if (result >= -4095 and result < 0) {
        errno = -result;
        return null;
    }
    return @ptrFromInt(@as(u32, @bitCast(result)));
}

pub export fn get_framebuffer_info(info: ?*anyopaque) c_int {
    return checked(syscall(43, @intFromPtr(info), 0, 0));
}

pub export fn sys_get_proc_uptime() u32 {
    return @bitCast(syscall(12, 0, 0, 0));
}

pub export fn sys_get_system_uptime() u32 {
    return @bitCast(syscall(58, 0, 0, 0));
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
