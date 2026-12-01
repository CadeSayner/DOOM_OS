const std = @import("std");
const os = @import("doom_os");

fn run() !void {
    try os.writeAll(1, "[server] Creating listener...\n");
    const listener = try os.socket();
    try os.listen(listener);
    try os.bind(listener, "socket-demo");

    try os.writeAll(1, "[server] Listening; waiting for a client...\n");
    const client = try os.accept(listener);
    try os.writeAll(1, "[server] Accepted client; reading message...\n");

    var buffer: [128]u8 = undefined;
    var log_buffer: [256]u8 = undefined;
    while (true) {
        const n = try os.read(client, &buffer);
        if (n == 0) break;
        const message = try std.fmt.bufPrint(&log_buffer, "[server] Received: {s}\n", .{buffer[0..n]});
        try os.writeAll(1, message);
    }

    try os.writeAll(1, "[server] Client disconnected; closing sockets.\n");
    try os.close(client);
    try os.close(listener);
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
