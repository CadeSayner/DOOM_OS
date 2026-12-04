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
const colors = Gfx.colors;
const KeyEvent = os.KeyEvent;
const MouseEvent = os.MouseEvent;

const titlebar_height: i32 = 24;
const titlebar_color: u32 = 0x001F242D;
const titlebar_border_color: u32 = 0x0030363D;
const wallpaper_color: u32 = colors.blue;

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

    pub fn setZIndex(self: *Window, z_index: u32) void {
        self.z_index = z_index;
    }

    pub fn getGlobalCoordinateRect(self: *Window) Rect {
        return .{
            .w = @intCast(self.surface.width),
            .h = @intCast(self.surface.height),
            .x = self.position.x,
            .y = self.position.y,
        };
    }

    pub fn getFrameRect(self: *const Window) Rect {
        return .{
            .x = self.position.x,
            .y = self.position.y - titlebar_height,
            .w = @intCast(self.surface.width),
            .h = @as(i32, @intCast(self.surface.height)) + titlebar_height,
        };
    }

    pub fn getTitlebarRect(self: *const Window) Rect {
        return .{
            .x = self.position.x,
            .y = self.position.y - titlebar_height,
            .w = @intCast(self.surface.width),
            .h = titlebar_height,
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
    wallpaper_surface: Surface,
    wall_paper: Rect,
    mouse_position: Point,
    screen_size: Size,
    // mouse_surface: Surface,

    pub fn init() !WindowManager {
        var wallpaper_image = try Image.load(os.allocator, "wallpaper_horizon.bmp");
        defer wallpaper_image.deinit(os.allocator);
        var wallpaper_surface = try wallpaper_image.surface(os.allocator);
        errdefer wallpaper_surface.deinit(os.allocator);

        const buffer = try os.mapLinearFramebuffer();
        const fb_info = try os.framebufferInfo();
        var window_manager = WindowManager{ .main_surface = Surface.init_borrow_pixels(buffer, fb_info.width, fb_info.height, fb_info.width), .wallpaper_surface = wallpaper_surface, .wall_paper = .{ .x = 0, .y = 0, .w = @intCast(fb_info.width), .h = @intCast(fb_info.height) }, .mouse_position = .{ .x = @intCast(fb_info.width / 2), .y = @intCast(fb_info.height / 2) }, .screen_size = .{ .height = fb_info.height, .width = fb_info.width } };

        // we start with the wallpaper as a dirty rect so that it gets drawn on the first frame
        try window_manager.dirty_rects.append(os.allocator, window_manager.wall_paper);
        return window_manager;
    }

    pub fn deinit(self: *WindowManager) void {
        self.main_surface.deinit(os.allocator);
        self.wallpaper_surface.deinit(os.allocator);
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

    pub fn handleKeyEvent(self: *WindowManager, event: KeyEvent) void {
        _ = self;
        _ = event;
    }

    pub fn handleMouseEvent(self: *WindowManager, event: MouseEvent) void {
        self.dirty_rects.append(os.allocator, .{.x = self.mouse_position.x, .y= self.mouse_position.y, .w = 10, .h = 10}) catch {};
        const max_x: i32 = @intCast(self.screen_size.width - 1);
        const max_y: i32 = @intCast(self.screen_size.height - 1);
        if (event.absolute) {
            self.mouse_position = .{
                .x = @intCast(@as(u64, event.x) * self.screen_size.width / 0x1_0000),
                .y = @intCast(@as(u64, event.y) * self.screen_size.height / 0x1_0000),
            };
        } else {
            self.mouse_position = .{
                .x = std.math.clamp(self.mouse_position.x + event.dx, 0, max_x),
                .y = std.math.clamp(self.mouse_position.y + event.dy, 0, max_y),
            };
        }
        self.dirty_rects.append(os.allocator, .{.x = self.mouse_position.x, .y= self.mouse_position.y, .w = 10, .h = 10}) catch {};
    }

    fn handleCreateWindow(self: *WindowManager, message: Requests.CreateWindow, allocator: std.mem.Allocator, socket: Socket) !void {
        const window = try Window.init(allocator, self.next_window_id, message.pid, message.size, message.position);
        const vaddr: usize = try os.mapBuffer(std.mem.sliceAsBytes(window.surface.pixels), message.pid);
        try self.windows.append(allocator, window);
        self.next_window_id += 1;
        sortWindows(&self.windows);
        const windowCreated: Events.WindowCreated = .{ .buffer_addr = vaddr, .buffer_len = message.size.area(), .window_id = window.id };
        try self.dirty_rects.append(allocator, window.getFrameRect());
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
            // first deal with the wallpaper
            const wallpaper_draw_rect = self.wall_paper.intersect(dirty_rect);
            if (wallpaper_draw_rect) |draw_rect| {
                self.main_surface.fillRect(draw_rect, wallpaper_color);
                self.main_surface.blit(draw_rect.x, draw_rect.y, &self.wallpaper_surface, draw_rect);
            }

            for (self.windows.items) |*window| {
                if (window.getGlobalCoordinateRect().intersect(dirty_rect)) |drawable_rect| {
                    const drawable_rect_window_space: Rect = .{
                        .w = drawable_rect.w,
                        .h = drawable_rect.h,
                        .x = drawable_rect.x - window.position.x,
                        .y = drawable_rect.y - window.position.y,
                    };
                    self.renderWindow(window, drawable_rect_window_space);
                }
                self.renderTitleBar(window, dirty_rect);
            }
        }

        // draw the mouse last
        self.renderMouse();

        self.dirty_rects.clearRetainingCapacity();
    }

    fn renderMouse(self: *WindowManager) void {
        const mouse_rect: Rect = .{
            .h = 10,
            .w = 10,
            .x = self.mouse_position.x,
            .y = self.mouse_position.y,
        };
        self.main_surface.fillRect(mouse_rect, colors.green);
    }

    fn renderWindow(self: *WindowManager, window: *Window, window_draw_rect: Rect) void {
        self.main_surface.blit(
            window.position.x + window_draw_rect.x,
            window.position.y + window_draw_rect.y,
            &window.surface,
            window_draw_rect,
        );
    }

    fn renderTitleBar(self: *WindowManager, window: *Window, damage_rect: Rect) void {
        const title_bar_rect = window.getTitlebarRect().intersect(damage_rect) orelse return;
        self.main_surface.fillRect(title_bar_rect, titlebar_color);
    }

    fn sendEvent(comptime T: type, request: T, socket: Socket) !void {
        const kind: Events.Kind = T.kind;
        const bytes = WMProto.Common.toBytes(T, &request);
        try WMProto.Common.sendMessage(&socket, @intFromEnum(kind), bytes);
    }
};
