const std = @import("std");
const os = @import("doom_os");
const Client = @import("wm_client").Client;
const Requests = @import("wm_proto").Requests;
const Gfx = @import("gfxlib");
const KeyEvent = os.KeyEvent;

const max_connect_attempts = 5;
const window_width = 400;
const window_height = 400;
const retry_delay_ms = 100;

var currentLine: u32 = 0;
var currentLinePosition: u32 = 0;

const characterWidth = 16;
const lineHeight = 20;

pub const std_options: std.Options = .{
    .logFn = os.logFn,
};

export fn main() c_int {
    run() catch |err| {
        std.log.err("Terminal failed: {s}", .{@errorName(err)});
        return 1;
    };
    return 0;
}

pub const WindowInfo = struct {
    window_id: u32,
    surface: Gfx.Surface,
};

pub fn run() !void {
    const terminal_font = Gfx.Font.init(Gfx.FontType.terminal8x16);
    const client = try connectWithRetry();
    defer client.deinit(os.allocator);

    const pid = try os.getpid();
    try client.sendRequest(Requests.CreateWindow, .{
        .position = .{ .x = 410, .y = 120 },
        .pid = pid,
        .size = .{ .width = window_width, .height = window_height },
    });

    var window = try getWindow(client);
    window.surface.clear(Gfx.colors.black);
    try sendDamage(client, window.window_id);

    const keyboard_fd = try os.open("/dev/input", os.OpenFlags.non_blocking);
    defer os.close(keyboard_fd) catch |err| std.log.warn("Keyboard close failed: {s}", .{@errorName(err)});
    const master_pty_fd = try os.open("/dev/pty", os.OpenFlags.masterpty);
    defer os.close(master_pty_fd) catch |err| std.log.warn("PTY close failed: {s}", .{@errorName(err)});

    var poll_fds = [_]os.PollFd{
        .{ .fd = keyboard_fd, .events = .{ .readable = true } },
        .{ .fd = master_pty_fd, .events = .{ .readable = true } },
    };
    while (true) {
        poll_fds[0].revents = .{};
        poll_fds[1].revents = .{};
        _ = try os.poll(&poll_fds, null);

        if (poll_fds[0].revents.readable) {
            var key_event: KeyEvent = undefined;
            const read = try os.read(keyboard_fd, std.mem.asBytes(&key_event));
            if (read != 0 and read != @sizeOf(KeyEvent)) return error.InvalidKeyEvent;
            if (read == @sizeOf(KeyEvent) and key_event.pressed != 0 and key_event.ascii != 0) {
                try os.writeAll(master_pty_fd, &.{key_event.ascii});
            }
        }

        if (poll_fds[1].revents.readable) {
            var output: [64]u8 = undefined;
            const read = try os.read(master_pty_fd, &output);
            var changed = false;
            for (output[0..read]) |byte| {
                changed = renderByte(&window.surface, &terminal_font, byte) or changed;
            }
            if (changed) try sendDamage(client, window.window_id);
        }
    }
}

fn renderByte(surface: *Gfx.Surface, font: *const Gfx.Font, byte: u8) bool {
    if (byte == '\n') {
        if (currentLine < window_height / lineHeight) currentLine += 1;
        currentLinePosition = 0;
        return false;
    }

    if (byte == '\r') {
        currentLinePosition = 0;
        return false;
    }

    if (byte == 0x08) {
        if (currentLinePosition == 0) return false;
        currentLinePosition -= 1;
        surface.drawChar(
            font,
            @intCast(currentLinePosition * characterWidth),
            @intCast(currentLine * lineHeight),
            ' ',
            Gfx.colors.white,
            Gfx.colors.black,
        );
        return true;
    }

    if (byte < 0x20 or byte == 0x7f) return false;

    if (currentLinePosition >= window_width / characterWidth) {
        currentLine += 1;
        currentLinePosition = 0;
    }
    if (currentLine >= window_height / lineHeight) {
        surface.clear(Gfx.colors.black);
        currentLine = 0;
    }

    surface.drawChar(
        font,
        @intCast(currentLinePosition * characterWidth),
        @intCast(currentLine * lineHeight),
        byte,
        Gfx.colors.white,
        Gfx.colors.black,
    );
    currentLinePosition += 1;
    return true;
}

fn sendDamage(client: *Client, window_id: u32) !void {
    try client.sendRequest(Requests.Damage, .{
        .window_id = window_id,
        .point = .{ .x = 0, .y = 0 },
        .size = .{ .width = window_width, .height = window_height },
    });
}

fn getWindow(client: *Client) !WindowInfo {
    var window_id: u32 = undefined;
    var surface: ?Gfx.Surface = null;
    while (surface == null) {
        switch (client.nextEvent(os.allocator) catch continue) {
            .WindowCreated => |event| {
                const pixel_count = @as(usize, window_width) * window_height;
                if (event.buffer_addr == 0 or event.buffer_len < pixel_count)
                    return error.InvalidWindowBuffer;
                const pixels: [*]u32 = @ptrFromInt(event.buffer_addr);
                surface = Gfx.Surface.init_borrow_pixels(
                    pixels[0..event.buffer_len],
                    window_width,
                    window_height,
                    window_width,
                );
                window_id = event.window_id;
            },
            .Resize => {},
        }
    }
    return .{ .surface = surface.?, .window_id = window_id };
}

fn connectWithRetry() !*Client {
    var attempt: u8 = 0;
    while (attempt < max_connect_attempts) : (attempt += 1) {
        if (Client.create(os.allocator, "/dev/wm")) |client| {
            return client;
        } else |_| {
            if (attempt + 1 < max_connect_attempts) try os.sleep(retry_delay_ms);
        }
    }
    return error.WindowManagerUnavailable;
}
