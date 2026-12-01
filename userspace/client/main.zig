const std = @import("std");
const os = @import("doom_os");

fn run() !void {
    try os.writeAll(1, "[client] Creating socket...\n");
    const socket = try os.socket();
    try os.writeAll(1, "[client] Waiting for the server...\n");
    try os.sleep(1000);
    var attempts: u8 = 0;
    while (true) {
        os.connect(socket, "socket-demo") catch |err| {
            if (err != error.ConnectionRefused or attempts == 100) return err;
            attempts += 1;
            try os.sleep(50);
            continue;
        };
        break;
    }
    try os.writeAll(1, "[client] Connected; sending message...\n");
    try os.sleep(1000);
    try os.writeAll(socket, "Hello from the client!");
    try os.writeAll(1, "[client] Message sent; pausing before closing.\n");
    try os.sleep(1000);
    try os.writeAll(1, "[client] Closing socket.\n");
    try os.close(socket);
}

export fn main() c_int {
    run() catch |err| {
        var buffer: [128]u8 = undefined;
        const message = std.fmt.bufPrint(&buffer, "[client] Error: {s}\n", .{@errorName(err)}) catch return 1;
        os.writeAll(1, message) catch return 1;
        return 1;
    };
    return 0;
}
