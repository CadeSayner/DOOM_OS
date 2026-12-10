const std = @import("std");
const os = @import("doom_os");

pub const std_options: std.Options = .{
    .logFn = os.logFn,
};

export fn main() c_int {
    var line_buffer: [256]u8 = undefined;
    while (true) {
        const line_length = readLine(&line_buffer) catch |err| {
            std.log.err("Shell input failed: {s}", .{@errorName(err)});
            return 1;
        } orelse return 0;
        _ = line_buffer[0..line_length];
    }
}

fn readLine(buffer: []u8) os.Error!?usize {
    var length: usize = 0;
    while (true) {
        var byte: [1]u8 = undefined;
        const bytes_read = try os.read(0, &byte);
        if (bytes_read == 0) {
            if (length == 0) return null;
            return length;
        }
        if (byte[0] == '\n') return length;
        if (length < buffer.len) {
            buffer[length] = byte[0];
            length += 1;
        }
    }
}
