const std = @import("std");
const WMProto = @import("wm_proto");
const Requests = WMProto.Requests;
const Events = WMProto.Events;
const Surface = @import("gfxlib").Surface;
const Rect = @import("gfxlib").Rect;
const os = @import("doom_os");
const Socket = os.Socket;

const Window = struct {
    id: u32,
    surface: Surface,
    owner_pid: u32,
};

pub const WindowManager = struct {
    windows: std.ArrayList(Window) = .empty,
    dirty_rects: std.ArrayList(Rect) = .empty,
    next_window_id: u32 = 1,

    pub fn handleMessage(self: *WindowManager, payload_bytes: []u8, kind: Requests.Kind, allocator: std.mem.Allocator, socket: Socket) !void {
        std.log.info("Received a message on the window manager side!", .{});
        switch (kind) {
            .CreateWindow => {
                const message = try WMProto.Common.fromBytes(Requests.CreateWindow, payload_bytes);
                try self.handleCreateWindow(message, allocator, socket);
            },
        }
    }

    fn handleCreateWindow(self: *WindowManager, message: Requests.CreateWindow, allocator: std.mem.Allocator, socket: Socket) !void {
        const pixel_buffer: []u32 = try allocator.alloc(u32, message.size.area());
        const window_surface: Surface = .{
            .height = message.size.height,
            .width = message.size.width,
            .stride = message.size.width,
            .pixels = @as([*]volatile u32, @ptrCast(pixel_buffer.ptr))[0..pixel_buffer.len],
        };

        const vaddr: usize = try os.mapBuffer(std.mem.sliceAsBytes(pixel_buffer), message.pid);
        const windowCreated: Events.WindowCreated = .{
            .buffer_addr = vaddr,
            .buffer_len = window_surface.pixels.len,
        };
        try self.windows.append(allocator, .{ .id = self.next_window_id, .surface = window_surface, .owner_pid = message.pid });
        self.next_window_id += 1;
        try sendEvent(Events.WindowCreated, windowCreated, socket);
    }

    pub fn composite(self: *WindowManager) void {
        _ = self;
    }

    fn sendEvent(comptime T: type, request: T, socket: Socket) !void {
        const kind: Events.Kind = T.kind;
        const bytes = WMProto.Common.toBytes(T, &request);
        try WMProto.Common.sendMessage(&socket, @intFromEnum(kind), bytes);
    }
};
