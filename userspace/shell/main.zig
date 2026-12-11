const std = @import("std");
const os = @import("doom_os");

pub const std_options: std.Options = .{
    .logFn = os.logFn,
};

var dirent_buffer: [128]os.Dirent = undefined;
var working_directory: []u8 = "";

export fn main() c_int {
    var line_buffer: [256]u8 = undefined;
    printNeofetch() catch |err| {
        std.log.err("System info display failed: {s}", .{@errorName(err)});
    };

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
        if (std.mem.eql(u8, command, "clear")) {
            os.stdout.writeAll("\x1b[0m\x1b[2J\x1b[H") catch |err| {
                std.log.err("Terminal clear failed: {s}", .{@errorName(err)});
                return 1;
            };
        } else if (std.mem.eql(u8, command, "ls")) {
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
        } else if (std.mem.startsWith(u8, command, "./")) {
            runProgram(command) catch |err| {
                std.log.err("Program execution failed: {s}", .{@errorName(err)});
            };
        } else {
            std.log.warn("Unknown command: {s}", .{command});
        }
    }
}

fn printNeofetch() !void {
    const info = try os.framebufferInfo();
    try os.stdout.writeAll(
        "\x1b[94m" ++
            " ____   ___   ___  __  __\n" ++
            "|  _ \\ / _ \\ / _ \\|  \\/  |\n" ++
            "| | | | | | | | | | |\\/| |\n" ++
            "| |_| | |_| | |_| | |  | |\n" ++
            "|____/ \\___/ \\___/|_|  |_|\n" ++
            "\x1b[0m\n",
    );

    const details = try std.fmt.allocPrint(
        os.allocator,
        "OS: DOOM OS\nKernel: Zig / x86\nShell: DOOM shell\nResolution: {d}x{d}\nUptime: {d}s\n\n",
        .{ info.width, info.height, os.systemUptime() },
    );
    defer os.allocator.free(details);
    try os.stdout.writeAll(details);
}

fn runProgram(command: []const u8) os.Error!void {
    var tokens = std.mem.tokenizeScalar(u8, command, ' ');
    const executable = tokens.next() orelse return error.InvalidArgument;
    const program_path: [:0]u8 = std.mem.joinZ(
        os.allocator,
        "",
        &.{ working_directory, executable },
    ) catch return error.OutOfMemory;
    defer os.allocator.free(program_path);

    var argv: [129: null]?[*:0]const u8 = [_:null]?[*:0]const u8{null} ** 129;
    var owned_arguments: [128]?[:0]u8 = [_]?[:0]u8{null} ** 128;
    defer {
        for (owned_arguments) |argument| {
            if (argument) |value| os.allocator.free(value);
        }
    }

    argv[0] = program_path;
    var argument_count: usize = 1;
    const is_doom = std.mem.eql(u8, executable, "./doom.elf");
    if (is_doom) {
        argv[argument_count] = "--from-shell";
        argument_count += 1;
    }

    while (tokens.next()) |argument| {
        if (is_doom and std.mem.eql(u8, argument, "--from-shell")) continue;
        if (argument_count >= argv.len) return error.InvalidArgument;
        const owned = os.allocator.dupeZ(u8, argument) catch return error.OutOfMemory;
        owned_arguments[argument_count - 1] = owned;
        argv[argument_count] = owned;
        argument_count += 1;
    }

    const pid = try os.spawn(program_path, &argv, null);
    const exit_code = try os.waitpid(pid);
    if (exit_code != 0) std.log.warn("Program exited with code {d}", .{exit_code});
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
