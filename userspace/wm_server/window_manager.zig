const std = @import("std");
const WMProto = @import("wm_proto");
const Requests = WMProto.Requests;
const Events = WMProto.Events;
const Gfx = @import("gfxlib");
const Surface = Gfx.Surface;
const Rect = Gfx.Rect;
const os = @import("doom_os");
const Socket = os.Socket;
const Size = WMProto.Common.Size;
const Point = WMProto.Common.Point;
const Image = Gfx.Image;

const Window = struct {
    id: u32,
    surface: Surface,
    owner_pid: u32,
    z_index: u32,
    position: Point,

    pub fn init(allocator: std.mem.Allocator, id: u32, owner_pid: u32, size: Size, position: Point) !Window {
        const window_surface = try Surface.init(allocator, size.width, size.height, size.width);
        return .{
            .id = id,
            .surface = window_surface,
            .owner_pid = owner_pid,
            .z_index = 0,
            .position = position,
        };
    }

    pub fn getGlobalCoordinateRect(self: *Window) Rect {
        return .{
            .w = @intCast(self.surface.width),
            .h = @intCast(self.surface.height),
            .x = self.position.x,
            .y = self.position.y,
        };
    }
    // surface init should actually allocate its own memory
    pub fn deinit(self: *Window, allocator: std.mem.Allocator) void {
        self.surface.deinit(allocator);
    }
};

fn lessThanZ(_: void, a: Window, b: Window) bool {
    return a.z_index < b.z_index;
}

fn sortWindows(windows: *std.ArrayList(Window)) void {
    std.mem.sort(Window, windows.items, {}, lessThanZ);
}

pub const WindowManager = struct {
    windows: std.ArrayList(Window) = .empty,
    dirty_rects: std.ArrayList(Rect) = .empty,
    next_window_id: u32 = 1,
    main_surface: Surface,

    pub fn init() !WindowManager {
        const buffer = try os.mapLinearFramebuffer();
        const fb_info = try os.framebufferInfo();
        return .{
            .main_surface = Surface.init_borrow_pixels(buffer, fb_info.width, fb_info.height, fb_info.width),
        };
    }

    pub fn deinit(self: *WindowManager) void {
        self.main_surface.deinit(os.allocator);
    }

    pub fn handleMessage(self: *WindowManager, payload_bytes: []u8, kind: Requests.Kind, allocator: std.mem.Allocator, socket: Socket) !void {
        std.log.info("Received a message on the window manager side!", .{});
        switch (kind) {
            .CreateWindow => {
                const message = try WMProto.Common.fromBytes(Requests.CreateWindow, payload_bytes);
                try self.handleCreateWindow(message, allocator, socket);
            },
            .Damage => {
                const message = try WMProto.Common.fromBytes(Requests.Damage, payload_bytes);
                try self.handleDamage(message, allocator);
            },
        }
    }

    fn handleCreateWindow(self: *WindowManager, message: Requests.CreateWindow, allocator: std.mem.Allocator, socket: Socket) !void {
        const window = try Window.init(allocator, self.next_window_id, message.pid, message.size, message.position);
        const vaddr: usize = try os.mapBuffer(std.mem.sliceAsBytes(window.surface.pixels), message.pid);
        try self.windows.append(allocator, window);
        self.next_window_id += 1;
        sortWindows(&self.windows);
        const windowCreated: Events.WindowCreated = .{ .buffer_addr = vaddr, .buffer_len = message.size.area(), .window_id = window.id };
        try sendEvent(Events.WindowCreated, windowCreated, socket);
    }

    fn handleDamage(self: *WindowManager, message: Requests.Damage, allocator: std.mem.Allocator) !void {
        const window = self.findWindowById(message.window_id) orelse return;
        try self.dirty_rects.append(allocator, .{
            .x = window.position.x + message.point.x,
            .y = window.position.y + message.point.y,
            .w = @intCast(message.size.width),
            .h = @intCast(message.size.height),
        });
    }

    pub fn findWindowById(self: *WindowManager, id: u32) ?*Window {
        for (self.windows.items) |*win| {
            if (win.id == id) return win;
        }
        return null;
    }

    pub fn composite(self: *WindowManager) void {
        if (self.dirty_rects.items.len == 0) {
            return;
        }
        // sort the windows just in case
        sortWindows(&self.windows);
        for (self.dirty_rects.items) |dirty_rect| {
            for (self.windows.items) |*window| {
                // const intersection_rect
                const drawable_rect = window.getGlobalCoordinateRect().intersect(dirty_rect) orelse continue;
                // now that we have the drawable rect we can blit the window onto the main framebuffer surface
                const drawable_rect_window_space: Rect = .{
                    .w = drawable_rect.w,
                    .h = drawable_rect.h,
                    .x = drawable_rect.x - window.position.x,
                    .y = drawable_rect.y - window.position.y,
                };
                self.main_surface.blit(window.position.x, window.position.y, &window.surface, drawable_rect_window_space);
            }
        }
        self.dirty_rects.clearRetainingCapacity();
    }

    fn sendEvent(comptime T: type, request: T, socket: Socket) !void {
        const kind: Events.Kind = T.kind;
        const bytes = WMProto.Common.toBytes(T, &request);
        try WMProto.Common.sendMessage(&socket, @intFromEnum(kind), bytes);
    }
};
