const Client = @import("wm_client").Client;
const Requests = @import("wm_proto").Requests;
const os = @import("doom_os");
const std = @import("std");
const gfxlib = @import("gfxlib");

const Surface = gfxlib.Surface;
const Rect = gfxlib.Rect;
const colors = gfxlib.colors;

const max_retry: u16 = 5;
const retry_delay_ms: u64 = 1000;
const win_width: u32 = 400;
const win_height: u32 = 400;
const box_rect: Rect = .{ .x = 100, .y = 100, .w = 100, .h = 100 };
const box_color: u32 = colors.red;

pub const std_options: std.Options = .{
    .logFn = os.logFn,
};

fn connectWithRetry() ?*Client {
    var attempts: u16 = 0;
    while (attempts < max_retry) : (attempts += 1) {
        if (Client.create(os.allocator, "/dev/wm")) |client| {
            return client;
        } else |_| {
            os.sleep(retry_delay_ms) catch {};
        }
    }
    return null;
}

export fn main() c_int {
    const client = connectWithRetry() orelse {
        std.log.err("Could not connect to the window manager", .{});
        return 1;
    };
    defer client.deinit(os.allocator);

    const pid = os.getpid() catch |err| {
        std.log.err("Failed to get current PID: {s}", .{@errorName(err)});
        return 1;
    };

    const create_msg: Requests.CreateWindow = .{
        .position = .{ .x = 100, .y = 100 },
        .size = .{ .width = win_width, .height = win_height },
        .pid = pid,
    };

    client.sendRequest(Requests.CreateWindow, create_msg) catch |err| {
        std.log.err("Failed to send create window request: {s}", .{@errorName(err)});
        return 1;
    };
    std.log.info("Connected to window manager and requested window", .{});

    var surface: ?Surface = null;
    var window_id: u32 = undefined;
    while (true) {
        const event = client.nextEvent(os.allocator) catch |err| {
            std.log.warn("Failed to read WM event: {s}", .{@errorName(err)});
            continue;
        };

        switch (event) {
            .WindowCreated => |win_event| {
                const ptr: [*]u32 = @ptrFromInt(win_event.buffer_addr);
                surface = Surface.init_borrow_pixels(ptr[0..win_event.buffer_len], win_width, win_height, win_width);
                window_id = win_event.window_id;
                std.log.info("Window framebuffer received ({d} pixels)", .{win_event.buffer_len});
            },
            else => {},
        }

        if (surface) |*surf| {
            surf.fillRect(.{ .h = 400, .w = 400, .x = 0, .y = 0 }, colors.white);
            surf.fillRect(box_rect, box_color);
            client.sendRequest(Requests.Damage, .{
                .point = .{ .x = 0, .y = 0 },
                .size = .{ .width = 400, .height = 400 },
                .window_id = window_id,
            }) catch |err| {
                std.log.err("Failed to send damage request: {s}", .{@errorName(err)});
            };
        }
    }
}
