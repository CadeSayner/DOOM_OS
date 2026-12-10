const std = @import("std");
const os = @import("doom_os");
const Client = @import("wm_client").Client;
const Requests = @import("wm_proto").Requests;
const Gfx = @import("gfxlib");
const Board = @import("board.zig").Board;
const Direction = @import("board.zig").Direction;

const window_width: u32 = 460;
const window_height: u32 = 520;
const max_connect_attempts: u8 = 5;
const retry_delay_ms: u32 = 1000;
const font = Gfx.Font.init(.terminal8x16);

const background = Gfx.colors.rgbToU32(250, 248, 239);
const board_background = Gfx.colors.rgbToU32(187, 173, 160);
const empty_tile = Gfx.colors.rgbToU32(205, 193, 180);
const dark_text = Gfx.colors.rgbToU32(119, 110, 101);
const light_text = Gfx.colors.rgbToU32(249, 246, 242);

pub const std_options: std.Options = .{
    .logFn = os.logFn,
};

export fn main() c_int {
    run() catch |err| {
        std.log.err("Termy48 failed: {s}", .{@errorName(err)});
        return 1;
    };
    return 0;
}

fn run() !void {
    const client = try connectWithRetry();
    defer client.deinit(os.allocator);

    const pid = try os.getpid();
    try client.sendRequest(Requests.CreateWindow, .{
        .position = .{ .x = 410, .y = 120 },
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
    try discardQueuedInput(input_fd);

    var board = Board.init(os.processUptime() ^ pid);
    var frame = surface.?;
    try drawBoard(&frame, &board);
    try sendDamage(client, window_id);

    var poll_fds = [_]os.PollFd{
        .{ .fd = input_fd, .events = .{ .readable = true } },
    };
    while (true) {
        poll_fds[0].revents = .{};
        if (try os.poll(&poll_fds, 250) == 0) continue;
        if (poll_fds[0].revents.error_condition or poll_fds[0].revents.invalid)
            return error.InputDeviceUnavailable;
        if (!poll_fds[0].revents.readable) continue;

        var event: os.KeyEvent = undefined;
        const bytes_read = try os.read(input_fd, std.mem.asBytes(&event));
        if (bytes_read == 0) continue;
        if (bytes_read != @sizeOf(os.KeyEvent)) return error.InvalidInputEvent;
        if (event.pressed == 0) continue;

        const action = handleKey(&board, event);
        if (action == .quit) return;
        if (action == .redraw) {
            try drawBoard(&frame, &board);
            try sendDamage(client, window_id);
        }
    }
}

const KeyAction = enum {
    ignored,
    redraw,
    quit,
};

fn handleKey(board: *Board, event: os.KeyEvent) KeyAction {
    if (event.extended != 0) {
        const direction: ?Direction = switch (event.scan_code) {
            0x48 => .up,
            0x50 => .down,
            0x4b => .left,
            0x4d => .right,
            else => null,
        };
        if (direction) |move| return if (board.slide(move)) .redraw else .ignored;
    }

    switch (event.ascii) {
        'w' => return if (board.slide(.up)) .redraw else .ignored,
        's' => return if (board.slide(.down)) .redraw else .ignored,
        'a' => return if (board.slide(.left)) .redraw else .ignored,
        'd' => return if (board.slide(.right)) .redraw else .ignored,
        'r', 'R' => {
            board.reset(os.processUptime() ^ 0x9e37_79b9);
            return .redraw;
        },
        'q', 'Q', 27 => return .quit,
        else => return .ignored,
    }
}

fn drawBoard(surface: *Gfx.Surface, board: *const Board) !void {
    surface.clear(background);
    surface.drawText(&font, 24, 20, "TERMY48", dark_text, null);

    var score_text: [32]u8 = undefined;
    const score = try std.fmt.bufPrint(&score_text, "SCORE {d}", .{board.score});
    surface.drawText(&font, 286, 20, score, dark_text, null);

    const grid_x: i32 = 51;
    const grid_y: i32 = 114;
    const cell_size: i32 = 82;
    const cell_gap: i32 = 10;
    surface.fillRect(.{ .x = 41, .y = 104, .w = 378, .h = 378 }, board_background);

    for (0..16) |index| {
        const row = index / 4;
        const col = index % 4;
        const value = board.tiles[index];
        const x = grid_x + @as(i32, @intCast(col)) * (cell_size + cell_gap);
        const y = grid_y + @as(i32, @intCast(row)) * (cell_size + cell_gap);
        const tile_rect = Gfx.Rect{ .x = x, .y = y, .w = cell_size, .h = cell_size };
        surface.fillRect(tile_rect, tileColor(value));
        if (value == 0) continue;

        var value_text: [16]u8 = undefined;
        const label = try std.fmt.bufPrint(&value_text, "{d}", .{value});
        const label_x = x + @divTrunc(cell_size - @as(i32, @intCast(label.len * 8)), 2);
        const label_y = y + @divTrunc(cell_size - 16, 2);
        surface.drawText(&font, label_x, label_y, label, if (value <= 4) dark_text else light_text, null);
    }

    const instructions = if (board.isGameOver())
        "NO MOVES - R RESTART - Q QUIT"
    else
        "WASD / ARROWS MOVE   R RESTART   Q QUIT";
    surface.drawText(&font, 24, 496, instructions, dark_text, null);
}

fn tileColor(value: u32) u32 {
    return switch (value) {
        0 => empty_tile,
        2 => Gfx.colors.rgbToU32(238, 228, 218),
        4 => Gfx.colors.rgbToU32(237, 224, 200),
        8 => Gfx.colors.rgbToU32(242, 177, 121),
        16 => Gfx.colors.rgbToU32(245, 149, 99),
        32 => Gfx.colors.rgbToU32(246, 124, 95),
        64 => Gfx.colors.rgbToU32(246, 94, 59),
        128 => Gfx.colors.rgbToU32(237, 207, 114),
        256 => Gfx.colors.rgbToU32(237, 204, 97),
        512 => Gfx.colors.rgbToU32(237, 200, 80),
        1024 => Gfx.colors.rgbToU32(237, 197, 63),
        else => Gfx.colors.rgbToU32(237, 194, 46),
    };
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

// should probably be in the lib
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
