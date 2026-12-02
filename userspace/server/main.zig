const std = @import("std");
const os = @import("doom_os");

fn run() !void {
    try os.writeAll(1, "[server] Creating listener...\n");
    var listener = try os.Socket.init();
    try listener.listen();
    try listener.bind("socket-demo");

    try os.writeAll(1, "[server] Listening; waiting for a client...\n");
    var client = try listener.accept();
    try os.writeAll(1, "[server] Accepted client; reading message...\n");

    var buffer: [128]u8 = undefined;
    var log_buffer: [256]u8 = undefined;
    while (true) {
        const n = try client.read(&buffer);
        if (n == 0) break;
        const message = try std.fmt.bufPrint(&log_buffer, "[server] Received: {s}\n", .{buffer[0..n]});
        try os.writeAll(1, message);
    }

    try os.writeAll(1, "[server] Client disconnected; closing sockets.\n");
    try client.close();
    try listener.close();
}

export fn main() c_int {
    run() catch |err| {
        var buffer: [128]u8 = undefined;
        const message = std.fmt.bufPrint(&buffer, "[server] Error: {s}\n", .{@errorName(err)}) catch return 1;
        os.writeAll(1, message) catch return 1;
        return 1;
    };
    return 0;
}
