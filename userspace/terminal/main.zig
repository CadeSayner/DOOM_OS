const std = @import("std");
const os = @import("doom_os");
const Client = @import("wm_client").Client;
const Requests = @import("wm_proto").Requests;
const Gfx = @import("gfxlib");
const KeyEvent = os.KeyEvent;

const max_connect_attempts = 5;
const window_width = 300;
const window_height = 400;
const retry_delay_ms = 100;
const horizontal_margin: u32 = 16;
const vertical_margin: u32 = 16;
const cursor_blink_ms: u32 = 500;
const prompt = "";
const prompt_columns: u32 = 0;

var currentLine: u32 = 0;
var currentLinePosition: u32 = 0;
var currentLinePromptWidth: u32 = 0;
var ansi_state: enum { normal, escape, csi } = .normal;
var ansi_parameter: u8 = 0;
var output_color: u32 = Gfx.colors.white;

const character_width: u32 = 8;
const line_height: u32 = 20;
const terminal_columns = (window_width - horizontal_margin * 2) / character_width;
const terminal_rows = (window_height - vertical_margin) / line_height;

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
        .position = .{ .x = 8, .y = 120 },
        .pid = pid,
        .size = .{ .width = window_width, .height = window_height },
    });

    var window = try getWindow(client);
    window.surface.clear(Gfx.colors.black);
    drawPrompt(&window.surface, &terminal_font);
    drawCursor(&window.surface, &terminal_font, true);
    try sendDamage(client, window.window_id);

    const keyboard_fd = try os.open("/dev/input", os.OpenFlags.non_blocking);
    defer os.close(keyboard_fd) catch |err| std.log.warn("Keyboard close failed: {s}", .{@errorName(err)});
    const master_pty_fd = try os.open("/dev/pty", os.OpenFlags.masterpty);
    defer os.close(master_pty_fd) catch |err| std.log.warn("PTY close failed: {s}", .{@errorName(err)});
    try discardQueuedInput(keyboard_fd);

    try os.execve("shell.elf", null, null);

    var poll_fds = [_]os.PollFd{
        .{ .fd = keyboard_fd, .events = .{ .readable = true } },
        .{ .fd = master_pty_fd, .events = .{ .readable = true } },
    };
    var cursor_visible = true;
    while (true) {
        poll_fds[0].revents = .{};
        poll_fds[1].revents = .{};
        const ready = try os.poll(&poll_fds, cursor_blink_ms);
        if (ready == 0) {
            cursor_visible = !cursor_visible;
            drawCursor(&window.surface, &terminal_font, cursor_visible);
            try sendDamage(client, window.window_id);
            continue;
        }

        if (poll_fds[0].revents.readable) {
            var key_event: KeyEvent = undefined;
            const read = try os.read(keyboard_fd, std.mem.asBytes(&key_event));
            if (read != 0 and read != @sizeOf(KeyEvent)) return error.InvalidKeyEvent;
            if (read == @sizeOf(KeyEvent) and key_event.pressed != 0 and key_event.ascii != 0) {
                drawCursor(&window.surface, &terminal_font, false);
                try os.writeAll(master_pty_fd, &.{key_event.ascii});
                cursor_visible = true;
            }
        }

        if (poll_fds[1].revents.readable) {
            var output: [64]u8 = undefined;
            const read = try os.read(master_pty_fd, &output);
            for (output[0..read]) |byte| {
                renderByte(&window.surface, &terminal_font, byte);
            }
            if (read != 0) {
                cursor_visible = true;
                drawCursor(&window.surface, &terminal_font, true);
                try sendDamage(client, window.window_id);
            }
        }
    }
}

fn renderByte(surface: *Gfx.Surface, font: *const Gfx.Font, byte: u8) void {
    switch (ansi_state) {
        .escape => {
            ansi_state = if (byte == '[') .csi else .normal;
            return;
        },
        .csi => {
            if (byte >= '0' and byte <= '9') {
                ansi_parameter = ansi_parameter * 10 + (byte - '0');
                return;
            }
            if (byte == 'm') {
                output_color = switch (ansi_parameter) {
                    0 => Gfx.colors.white,
                    94 => Gfx.colors.rgbToU32(95, 175, 255),
                    else => output_color,
                };
            } else if (byte == 'J' and ansi_parameter == 2) {
                surface.clear(Gfx.colors.black);
                currentLine = 0;
                currentLinePosition = 0;
                currentLinePromptWidth = 0;
            } else if (byte == 'H') {
                currentLine = 0;
                currentLinePosition = 0;
                currentLinePromptWidth = 0;
            }
            ansi_state = .normal;
            ansi_parameter = 0;
            return;
        },
        .normal => {},
    }
    if (byte == 0x1b) {
        ansi_state = .escape;
        return;
    }

    if (byte == '\n') {
        if (currentLine + 1 < terminal_rows) {
            currentLine += 1;
        } else {
            scrollUp(surface);
            currentLine = terminal_rows - 1;
        }
        drawPrompt(surface, font);
        return;
    }

    if (byte == '\r') {
        currentLinePosition = currentLinePromptWidth;
        return;
    }

    if (byte == 0x08) {
        if (currentLinePosition <= currentLinePromptWidth) return;
        currentLinePosition -= 1;
        surface.drawChar(
            font,
            @intCast(horizontal_margin + currentLinePosition * character_width),
            @intCast(vertical_margin + currentLine * line_height),
            ' ',
            Gfx.colors.white,
            Gfx.colors.black,
        );
        return;
    }

    if (byte < 0x20 or byte == 0x7f) return;

    if (currentLinePosition >= terminal_columns) {
        currentLine += 1;
        currentLinePosition = 0;
        currentLinePromptWidth = 0;
    }
    if (currentLine >= terminal_rows) {
        scrollUp(surface);
        currentLine = terminal_rows - 1;
    }

    surface.drawChar(
        font,
        @intCast(horizontal_margin + currentLinePosition * character_width),
        @intCast(vertical_margin + currentLine * line_height),
        byte,
        output_color,
        Gfx.colors.black,
    );
    currentLinePosition += 1;
}

fn scrollUp(surface: *Gfx.Surface) void {
    const stride: usize = surface.stride;
    const row_pixels = @as(usize, line_height) * stride;

    var row: u32 = 0;
    while (row + 1 < terminal_rows) : (row += 1) {
        const destination = @as(usize, vertical_margin + row * line_height) * stride;
        const source = destination + row_pixels;
        for (0..row_pixels) |pixel| {
            surface.pixels[destination + pixel] = surface.pixels[source + pixel];
        }
    }

    surface.fillRect(.{
        .x = 0,
        .y = @intCast(vertical_margin + (terminal_rows - 1) * line_height),
        .w = @intCast(surface.width),
        .h = @intCast(line_height),
    }, Gfx.colors.black);
}

fn drawPrompt(surface: *Gfx.Surface, font: *const Gfx.Font) void {
    surface.drawText(
        font,
        @intCast(horizontal_margin),
        @intCast(vertical_margin + currentLine * line_height),
        prompt,
        Gfx.colors.rgbToU32(80, 220, 140),
        null,
    );
    currentLinePosition = prompt_columns;
    currentLinePromptWidth = prompt_columns;
}

fn drawCursor(surface: *Gfx.Surface, font: *const Gfx.Font, visible: bool) void {
    surface.drawChar(
        font,
        @intCast(horizontal_margin + currentLinePosition * character_width),
        @intCast(vertical_margin + currentLine * line_height),
        if (visible) '_' else ' ',
        Gfx.colors.rgbToU32(80, 220, 140),
        Gfx.colors.black,
    );
}

fn sendDamage(client: *Client, window_id: u32) !void {
    try client.sendRequest(Requests.Damage, .{
        .window_id = window_id,
        .point = .{ .x = 0, .y = 0 },
        .size = .{ .width = window_width, .height = window_height },
    });
}

fn discardQueuedInput(keyboard_fd: os.Fd) !void {
    while (true) {
        var event: KeyEvent = undefined;
        const read = try os.read(keyboard_fd, std.mem.asBytes(&event));
        if (read == 0) return;
        if (read != @sizeOf(KeyEvent)) return error.InvalidKeyEvent;
    }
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
