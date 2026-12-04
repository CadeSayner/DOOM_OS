const std = @import("std");
const os = @import("doom_os");
const Client = @import("wm_client").Client;
const Requests = @import("wm_proto").Requests;
const Gfx = @import("gfxlib");
const Calculator = @import("calculator.zig").Calculator;
const KeyAction = @import("calculator.zig").KeyAction;

const window_width: u32 = 344;
const window_height: u32 = 440;
const initial_window_x: i32 = 520;
const initial_window_y: i32 = 120;
const button_width: i32 = 68;
const button_height: i32 = 46;
const button_gap: i32 = 8;
const button_start_x: i32 = 24;
const button_start_y: i32 = 124;
const max_connect_attempts: u8 = 5;
const retry_delay_ms: u32 = 1000;
const font = Gfx.Font.init(.terminal8x16);

const background = Gfx.colors.rgbToU32(232, 237, 243);
const display_color = Gfx.colors.rgbToU32(28, 36, 48);
const button_color = Gfx.colors.rgbToU32(249, 250, 252);
const operator_color = Gfx.colors.rgbToU32(212, 225, 238);
const accent_color = Gfx.colors.rgbToU32(41, 101, 156);
const text_color = Gfx.colors.rgbToU32(35, 44, 56);

const key_labels = [_][]const u8{
    "C", "/", "*", "DEL",
    "7", "8", "9", "-",
    "4", "5", "6", "+",
    "1", "2", "3", "=",
    "0", ".", "",  "",
};

pub const std_options: std.Options = .{
    .logFn = os.logFn,
};

export fn main() c_int {
    run() catch |err| {
        std.log.err("Calculator failed: {s}", .{@errorName(err)});
        return 1;
    };
    return 0;
}

fn run() !void {
    const client = try connectWithRetry();
    defer client.deinit(os.allocator);

    const pid = try os.getpid();
    try client.sendRequest(Requests.CreateWindow, .{
        .position = .{ .x = initial_window_x, .y = initial_window_y },
        .pid = pid,
        .size = .{ .width = window_width, .height = window_height },
    });

    var window_id: u32 = undefined;
    var surface: ?Gfx.Surface = null;
    while (surface == null) {
        switch (try client.nextEvent(os.allocator)) {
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

    const input_fd = try os.open("/dev/input", os.OpenFlags.non_blocking);
    defer os.close(input_fd) catch |err| std.log.warn("Input close failed: {s}", .{@errorName(err)});
    const mouse_fd = try os.open("/dev/mouse", os.OpenFlags.non_blocking);
    defer os.close(mouse_fd) catch |err| std.log.warn("Mouse close failed: {s}", .{@errorName(err)});
    try discardQueuedInput(input_fd);
    const framebuffer = try os.framebufferInfo();
    var pointer = PointerState.init(framebuffer.width, framebuffer.height, initial_window_x, initial_window_y);
    try catchUpMouse(mouse_fd, &pointer);

    var calculator = Calculator.init();
    var frame = surface.?;
    try drawCalculator(&frame, &calculator);
    try sendDamage(client, window_id);

    var poll_fds = [_]os.PollFd{
        .{ .fd = input_fd, .events = .{ .readable = true } },
        .{ .fd = mouse_fd, .events = .{ .readable = true } },
    };
    while (true) {
        for (&poll_fds) |*poll_fd| poll_fd.revents = .{};
        if (try os.poll(&poll_fds, 250) == 0) continue;
        for (poll_fds) |poll_fd| {
            if (poll_fd.revents.error_condition or poll_fd.revents.invalid)
                return error.InputDeviceUnavailable;
        }

        var redraw = false;
        if (poll_fds[0].revents.readable) {
            var event: os.KeyEvent = undefined;
            const bytes_read = try os.read(input_fd, std.mem.asBytes(&event));
            if (bytes_read != 0) {
                if (bytes_read != @sizeOf(os.KeyEvent)) return error.InvalidInputEvent;
                if (event.pressed != 0) {
                    if (calculatorKey(event)) |key| {
                        const action = calculator.press(key);
                        if (action == .quit) return;
                        redraw = action == .changed;
                    }
                }
            }
        }

        if (poll_fds[1].revents.readable) {
            var event: os.MouseEvent = undefined;
            const bytes_read = try os.read(mouse_fd, std.mem.asBytes(&event));
            if (bytes_read != 0) {
                if (bytes_read != @sizeOf(os.MouseEvent)) return error.InvalidMouseEvent;
                if (pointer.update(event, true)) {
                    if (buttonKeyAt(
                        pointer.x - pointer.window_x,
                        pointer.y - pointer.window_y,
                    )) |key| {
                        const action = calculator.press(key);
                        if (action == .quit) return;
                        redraw = redraw or action == .changed;
                    }
                }
            }
        }

        if (redraw) {
            try drawCalculator(&frame, &calculator);
            try sendDamage(client, window_id);
        }
    }
}

fn calculatorKey(event: os.KeyEvent) ?u8 {
    if (event.ascii >= '0' and event.ascii <= '9') return event.ascii;
    switch (event.ascii) {
        'c', 'C', 'q', 'Q', 27 => return event.ascii,
        else => {},
    }

    return switch (event.scan_code) {
        0x09 => if (event.shift != 0) '*' else null,
        0x0c => '-',
        0x0d => if (event.shift != 0) '+' else '=',
        0x0e => '\x08',
        0x1c => '\n',
        0x34 => '.',
        0x35 => '/',
        else => null,
    };
}

fn drawCalculator(surface: *Gfx.Surface, calculator: *const Calculator) !void {
    surface.clear(background);
    surface.drawText(&font, 24, 16, "KEYBOARD CALCULATOR", text_color, null);
    surface.fillRect(.{ .x = 20, .y = 40, .w = 304, .h = 70 }, display_color);

    const operation = calculator.operationText();
    surface.drawText(&font, 32, 48, operation, Gfx.colors.rgbToU32(145, 164, 184), null);
    const display = calculator.text();
    const display_x = 312 - @as(i32, @intCast(display.len * 8));
    surface.drawText(&font, @max(display_x, 32), 78, display, Gfx.colors.white, null);

    for (key_labels, 0..) |label, index| {
        if (label.len == 0) continue;
        const row = index / 4;
        const col = index % 4;
        const x = button_start_x + @as(i32, @intCast(col)) * (button_width + button_gap);
        const y = button_start_y + @as(i32, @intCast(row)) * (button_height + button_gap);
        const is_operator = std.mem.indexOf(u8, "+-*/=", label) != null;
        surface.fillRect(
            .{ .x = x, .y = y, .w = button_width, .h = button_height },
            if (is_operator) operator_color else button_color,
        );
        surface.drawRect(.{ .x = x, .y = y, .w = button_width, .h = button_height }, 1, Gfx.colors.rgbToU32(199, 208, 218));
        const label_x = x + @divTrunc(button_width - @as(i32, @intCast(label.len * 8)), 2);
        const label_y = y + @divTrunc(button_height - 16, 2);
        surface.drawText(&font, label_x, label_y, label, if (is_operator) accent_color else text_color, null);
    }

    surface.drawText(&font, 24, 402, "KEYS: 0-9  + - * /  ENTER =  C CLEAR", text_color, null);
    surface.drawText(&font, 24, 420, "BACKSPACE EDITS  Q / ESC QUITS", text_color, null);
}

const PointerState = struct {
    x: i32,
    y: i32,
    window_x: i32,
    window_y: i32,
    screen_width: u32,
    screen_height: u32,
    left_down: bool = false,
    dragging_window: bool = false,

    fn init(screen_width: u32, screen_height: u32, window_x: i32, window_y: i32) PointerState {
        return .{
            .x = @intCast(screen_width / 2),
            .y = @intCast(screen_height / 2),
            .window_x = window_x,
            .window_y = window_y,
            .screen_width = screen_width,
            .screen_height = screen_height,
        };
    }

    fn update(self: *PointerState, event: os.MouseEvent, track_drag: bool) bool {
        const old_x = self.x;
        const old_y = self.y;
        if (event.absolute) {
            self.x = @intCast(@as(u64, event.x) * self.screen_width / 0x1_0000);
            self.y = @intCast(@as(u64, event.y) * self.screen_height / 0x1_0000);
        } else {
            const max_x: i32 = @intCast(self.screen_width - 1);
            const max_y: i32 = @intCast(self.screen_height - 1);
            self.x = std.math.clamp(self.x + event.dx, 0, max_x);
            self.y = std.math.clamp(self.y + event.dy, 0, max_y);
        }

        const pressed = event.left and !self.left_down;
        if (track_drag) {
            if (pressed) {
                self.dragging_window = self.inTitlebar();
            } else if (!event.left) {
                self.dragging_window = false;
            } else if (self.dragging_window) {
                self.window_x += self.x - old_x;
                self.window_y += self.y - old_y;
            }
        }
        self.left_down = event.left;
        return pressed;
    }

    fn inTitlebar(self: *const PointerState) bool {
        return self.x >= self.window_x and
            self.x < self.window_x + @as(i32, @intCast(window_width)) and
            self.y >= self.window_y - 24 and self.y < self.window_y;
    }
};

fn buttonKeyAt(x: i32, y: i32) ?u8 {
    if (x < button_start_x or y < button_start_y) return null;
    const local_x = x - button_start_x;
    const local_y = y - button_start_y;
    const column_pitch = button_width + button_gap;
    const row_pitch = button_height + button_gap;
    const col = @divTrunc(local_x, column_pitch);
    const row = @divTrunc(local_y, row_pitch);
    if (col >= 4 or row >= 5 or @mod(local_x, column_pitch) >= button_width or
        @mod(local_y, row_pitch) >= button_height) return null;

    const label = key_labels[@as(usize, @intCast(row)) * 4 + @as(usize, @intCast(col))];
    if (label.len == 0) return null;
    if (std.mem.eql(u8, label, "DEL")) return '\x08';
    return label[0];
}

fn catchUpMouse(mouse_fd: os.Fd, pointer: *PointerState) !void {
    while (true) {
        var event: os.MouseEvent = undefined;
        const bytes_read = try os.read(mouse_fd, std.mem.asBytes(&event));
        if (bytes_read == 0) return;
        if (bytes_read != @sizeOf(os.MouseEvent)) return error.InvalidMouseEvent;
        _ = pointer.update(event, false);
    }
}

fn sendDamage(client: *Client, window_id: u32) !void {
    try client.sendRequest(Requests.Damage, .{
        .window_id = window_id,
        .point = .{ .x = 0, .y = 0 },
        .size = .{ .width = window_width, .height = window_height },
    });
}

fn discardQueuedInput(input_fd: os.Fd) !void {
    while (true) {
        var event: os.KeyEvent = undefined;
        const bytes_read = try os.read(input_fd, std.mem.asBytes(&event));
        if (bytes_read == 0) return;
        if (bytes_read != @sizeOf(os.KeyEvent)) return error.InvalidInputEvent;
    }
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
