const std = @import("std");
const WMProto = @import("wm_proto");
const Requests = WMProto.Requests;
const Surface = @import("gfxlib").Surface;
const Rect = @import("gfxlib").Rect;
const os = @import("doom_os");

const Window = struct {
    id: u32,
    surface: Surface,
    owner_pid: u32,
};

pub const WindowManager = struct {
    windows: std.ArrayList(Window) = .empty,
    dirty_rects: std.ArrayList(Rect) = .empty,

    pub fn handleMessage(self: *WindowManager, payload_bytes: []u8, kind: Requests.Kind, allocator: std.mem.Allocator) !void {
        std.log.info("Received a message on the window manager side!", .{});
        switch (kind) {
            .CreateWindow => {
                const message = try WMProto.Common.fromBytes(Requests.CreateWindow, payload_bytes);
                try self.handleCreateWindow(message, allocator);
            },
        }
    }

    fn handleCreateWindow(self: *WindowManager, message: Requests.CreateWindow, allocator: std.mem.Allocator) !void {
        _ = self;
        const pixel_buffer: []u32 = try allocator.alloc(u32, message.size.area());
        const window_surface: Surface = .{
            .height = message.size.height,
            .width = message.size.width,
            .stride = message.size.width,
            .pixels = @as([*]volatile u32, @ptrCast(pixel_buffer.ptr))[0..pixel_buffer.len],
        };

        const vaddr: usize = try os.mapBuffer(std.mem.sliceAsBytes(pixel_buffer), message.pid);
        _ = vaddr;
        _ = window_surface;
    }

    pub fn composite(self: *WindowManager) void {
        _ = self;
    }
};
