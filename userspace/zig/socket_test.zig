const std = @import("std");
const Socket = @import("os.zig").Socket;

export var errno: c_int = 0;
var closed_fd: c_int = -1;
var last_fd: c_int = -1;
var written: usize = 0;

export fn socket() c_int {
    return 7;
}

export fn listen(fd: c_int) c_int {
    last_fd = fd;
    return 0;
}

export fn bind(fd: c_int, address: [*]const u8, len: usize) c_int {
    last_fd = fd;
    if (!std.mem.eql(u8, address[0..len], "server")) return -1;
    return 0;
}

export fn connect(fd: c_int, address: [*]const u8, len: usize) c_int {
    return bind(fd, address, len);
}

export fn accept(fd: c_int) c_int {
    last_fd = fd;
    return 8;
}

export fn read(fd: c_int, buffer: [*]u8, len: usize) isize {
    last_fd = fd;
    if (len == 0) return 0;
    buffer[0] = 'x';
    return 1;
}

export fn read_full(fd: c_int, buffer: [*]u8, len: usize) isize {
    return read(fd, buffer, len);
}

export fn write(fd: c_int, _: [*]const u8, len: usize) isize {
    last_fd = fd;
    if (fd < 0) {
        errno = 9;
        return -1;
    }
    const n = @min(len, 2);
    written += n;
    return @intCast(n);
}

export fn close(fd: c_int) c_int {
    if (fd < 0) {
        errno = 9;
        return -1;
    }
    closed_fd = fd;
    return 0;
}

test "socket wraps connection, IO and close" {
    var listener = try Socket.init();
    try listener.listen();
    try listener.bind("server");
    try std.testing.expectEqual(7, last_fd);
    var peer = try listener.accept();
    var buffer: [4]u8 = undefined;
    try std.testing.expectEqual(1, try peer.readFull(&buffer));
    try std.testing.expectEqual('x', buffer[0]);
    try std.testing.expectEqual(8, last_fd);
    written = 0;
    try peer.writeAll("hello");
    try std.testing.expectEqual(5, written);
    try peer.close();
    try std.testing.expectEqual(8, closed_fd);
    try std.testing.expectError(error.BadFileDescriptor, peer.close());
    try listener.connect("server");
    try listener.close();
    try std.testing.expectEqual(7, closed_fd);
}

test "socket write errors are reported" {
    var peer = try Socket.init();
    try peer.close();
    try std.testing.expectError(error.BadFileDescriptor, peer.write("x"));
    try std.testing.expectError(error.WriteFailed, peer.writeAll("x"));
}
