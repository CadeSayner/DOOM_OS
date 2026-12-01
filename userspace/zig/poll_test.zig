const std = @import("std");
const os = @import("os.zig");

export var errno: c_int = 0;
var observed_timeout: c_int = 0;

export fn poll(fds: [*]os.PollFd, count: u32, timeout: c_int) c_int {
    observed_timeout = timeout;
    if (count == 0) {
        errno = 22;
        return -1;
    }
    if (@as(u16, @bitCast(fds[0].events)) != 0x005) {
        errno = 22;
        return -1;
    }
    fds[0].revents = .{ .readable = true, .hangup = true };
    return 1;
}

test "poll uses C flags, updates results, and translates errors" {
    try std.testing.expectEqual(@as(usize, 8), @sizeOf(os.PollFd));
    try std.testing.expectEqual(@as(usize, 4), @offsetOf(os.PollFd, "events"));
    try std.testing.expectEqual(@as(usize, 6), @offsetOf(os.PollFd, "revents"));
    var fds = [_]os.PollFd{.{ .fd = 3, .events = .{ .readable = true, .writable = true } }};
    try std.testing.expectEqual(@as(usize, 1), try os.poll(&fds, null));
    try std.testing.expectEqual(@as(c_int, -1), observed_timeout);
    try std.testing.expect(fds[0].revents.readable and fds[0].revents.hangup);
    try std.testing.expectEqual(@as(u16, 0x11), @as(u16, @bitCast(fds[0].revents)));
    try std.testing.expectEqual(@as(usize, 1), try os.poll(&fds, 25));
    try std.testing.expectEqual(@as(c_int, 25), observed_timeout);
    try std.testing.expectError(error.InvalidArgument, os.poll(fds[0..0], 0));
}
