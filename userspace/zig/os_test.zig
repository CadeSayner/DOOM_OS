const std = @import("std");
const os = @import("os.zig");

export var errno: c_int = 0;
var last_address: []const u8 = "";

export fn socket() c_int {
    errno = 24;
    return -1;
}

export fn bind(_: c_int, address: [*]const u8, len: usize) c_int {
    last_address = address[0..len];
    return 0;
}

export fn read_full(_: c_int, buffer: [*]u8, count: usize) isize {
    if (count > 0) buffer[0] = 42;
    return @intCast(@min(count, 1));
}

test "socket errors are translated and addresses keep their byte length" {
    try std.testing.expectError(error.TooManyOpenFiles, os.socket());
    const address = [_]u8{ 'a', 0, 'b' };
    try os.bind(5, &address);
    try std.testing.expectEqualSlices(u8, &address, last_address);
}

test "readFull returns a short count on EOF" {
    var buffer: [3]u8 = undefined;
    try std.testing.expectEqual(@as(usize, 1), try os.readFull(5, &buffer));
    try std.testing.expectEqual(@as(u8, 42), buffer[0]);
}
