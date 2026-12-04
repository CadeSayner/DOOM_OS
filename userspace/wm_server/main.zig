const Server = @import("server.zig").WMServer;
const std = @import("std");
const os = @import("doom_os");

pub const std_options: std.Options = .{
    .logFn = os.logFn,
};

export fn main() c_int {
    var server: Server = Server.init() catch return -1;
    defer server.deinit();
    server.run() catch |err| {
        var buffer: [128]u8 = undefined;
        const message = std.fmt.bufPrint(&buffer, "[server] Error: {s}\n", .{@errorName(err)}) catch return 1;
        os.writeAll(1, message) catch return -1;
        return 1;
    };
    return 0;
}
