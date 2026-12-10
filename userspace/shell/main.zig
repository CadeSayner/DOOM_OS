const std = @import("std");
const os = @import("doom_os");

pub const std_options: std.Options = .{
    .logFn = os.logFn,
};

var dirent_buffer: [128]os.Dirent = undefined;
var working_directory: []u8 = "";

export fn main() c_int {
    var line_buffer: [256]u8 = undefined;
    while (true) {
        writePrompt() catch |err| {
            std.log.err("Prompt write failed: {s}", .{@errorName(err)});
            return 1;
        };
        const line_length = readLine(&line_buffer) catch |err| {
            std.log.err("Shell input failed: {s}", .{@errorName(err)});
            return 1;
        } orelse return 0;
        const command = line_buffer[0..line_length];
        if (std.mem.eql(u8, command, "ls")) {
            const entries = os.getDents(working_directory, dirent_buffer[0..]) catch |err| {
                std.log.err("Directory listing failed: {s}", .{@errorName(err)});
                continue;
            };
            for (entries, 0..) |entry, index| {
                const name = entry.name[0..entry.name_len];
                var already_printed = false;
                for (entries[0..index]) |previous| {
                    if (std.mem.eql(
                        u8,
                        previous.name[0..previous.name_len],
                        name,
                    )) {
                        already_printed = true;
                        break;
                    }
                }
                if (already_printed) continue;
                writeEntry(entry) catch |err| {
                    std.log.err("Failed writing directory entry: {s}", .{@errorName(err)});
                    return 1;
                };
            }
        } else if (std.mem.startsWith(u8, command, "cd ")) {
            const target = std.mem.trimEnd(u8, command[3..], "/");
            if (target.len == 0) continue;
            const entries = os.getDents(working_directory, dirent_buffer[0..]) catch |err| {
                std.log.err("Directory lookup failed: {s}", .{@errorName(err)});
                continue;
            };
            var found = false;
            for (entries) |entry| {
                if (!entry.is_dir or !std.mem.eql(u8, entry.name[0..entry.name_len], target)) continue;
                const new_path = std.mem.concat(
                    os.allocator,
                    u8,
                    &.{ working_directory, target, "/" },
                ) catch |err| {
                    std.log.err("Directory path allocation failed: {s}", .{@errorName(err)});
                    return 1;
                };
                if (working_directory.len != 0) os.allocator.free(working_directory);
                working_directory = new_path;
                found = true;
                break;
            }
            if (!found) std.log.warn("Directory not found: {s}", .{target});
        }
    }
}

fn writePrompt() error{WriteFailed}!void {
    try os.stdout.writeAll("user:~");
    if (working_directory.len != 0) {
        try os.stdout.writeAll("/");
        try os.stdout.writeAll(working_directory[0 .. working_directory.len - 1]);
    }
    try os.stdout.writeAll("$ ");
}

fn writeEntry(entry: os.Dirent) error{WriteFailed}!void {
    if (entry.is_dir) try os.stdout.writeAll("\x1b[94m");
    try os.stdout.writeAll(entry.name[0..entry.name_len]);
    if (entry.is_dir) try os.stdout.writeAll("\x1b[0m");
    try os.stdout.writeAll("\n");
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
