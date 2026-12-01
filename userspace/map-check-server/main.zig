const std = @import("std");
const os = @import("doom_os");

fn run() !void {
    const listener = try os.socket();
    try os.listen(listener);
    try os.bind(listener, "map-check");
    const fd = try os.accept(listener);
    var pid_bytes: [4]u8 = undefined;
    std.mem.writeInt(u32, &pid_bytes, try os.getpid(), .little);
    try os.writeAll(fd, &pid_bytes);
    var address_bytes: [4]u8 = undefined;
    if (try os.readFull(fd, &address_bytes) != 4) return error.ShortRead;
    const address = std.mem.readInt(u32, &address_bytes, .little);
    const bytes: [*]volatile u8 = @ptrFromInt(address);
    if (bytes[0] != 42 or bytes[4096] != 43) return error.ContentsWrong;
    bytes[0] = 55;
    bytes[4096] = 56;
    try os.writeAll(fd, &.{1});
    var done: [1]u8 = undefined;
    if (try os.readFull(fd, &done) != 1 or done[0] != 'd') return error.BadDone;
    try os.close(fd);
    try os.close(listener);
    try os.writeAll(1, "[map-check] target PASS\n");
}

export fn main() c_int {
    run() catch |err| {
        var buffer: [128]u8 = undefined;
        const msg = std.fmt.bufPrint(&buffer, "[map-check] target FAIL {s}\n", .{@errorName(err)}) catch return 1;
        os.writeAll(1, msg) catch return 1;
        return 1;
    };
    return 0;
}
