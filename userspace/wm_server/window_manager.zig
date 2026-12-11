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
const bevel_highlight = colors.rgbToU32(205, 220, 237);
const bevel_light = colors.rgbToU32(117, 145, 174);
const bevel_shadow = colors.rgbToU32(20, 29, 42);
const bevel_dark = colors.rgbToU32(62, 77, 95);
const wallpaper_color: u32 = colors.blue;
const taskbar_height: i32 = 48;
const taskbar_color: u32 = 0x0018202A;
const taskbar_border_color: u32 = 0x00434A56;
const taskbar_button_color: u32 = 0x00303945;
const taskbar_button_size: i32 = 40;
const taskbar_button_padding: i32 = 4;
const taskbar_button_x: i32 = 8;
const taskbar_button_gap: i32 = 8;

const TaskbarApp = struct {
    executable: [:0]const u8,
    icon_path: ?[]const u8,
};

const taskbar_apps = [_]TaskbarApp{
    .{ .executable = "doom.elf", .icon_path = "doom-icon.bmp" },
    .{ .executable = "termy48.elf", .icon_path = "termy48-icon.bmp" },
    .{ .executable = "terminal.elf", .icon_path = null },
    .{ .executable = "calculator.elf", .icon_path = "calculator-icon.bmp" },
};

const close_button_padding: i32 = 4;
const close_button_size: i32 = 16;
const maximise_button_padding: i32 = 4;
const maximise_button_size: i32 = 16;

const close_icon_bitmap = [_][]const u8{
    "XX.....XX",
    "XX.....XX",
    "..XX.XX..",
    "...XXX...",
    "....X....",
    "...XXX...",
    "..XX.XX..",
    "XX.....XX",
    "XX.....XX",
};

const maximise_icon_bitmap = [_][]const u8{
    "XXXXXXXXX",
    "XX.....XX",
    "XX.....XX",
    "XX.....XX",
    "XX.....XX",
    "XX.....XX",
    "XX.....XX",
    "XX.....XX",
    "XXXXXXXXX",
};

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

    pub fn getMaximiseRect(self: *const Window) Rect {
        const tb = self.getTitlebarRect();
        const close = self.getCloseButtonRect();
        const btn_size = @min(maximise_button_size, @max(tb.h - maximise_button_padding * 2, 0));
        const x1: i64 = @as(i64, close.x) - maximise_button_padding - btn_size;
        if (btn_size == 0 or close.w == 0 or x1 < tb.x) {
            return .{ .x = tb.x, .y = tb.y, .w = 0, .h = 0 };
        }

        const y1: i64 = @as(i64, tb.y) + @divFloor(@as(i64, tb.h) - btn_size, 2);
        return .{
            .x = @intCast(x1),
            .y = @intCast(y1),
            .w = btn_size,
            .h = btn_size,
        };
    }

    pub fn getCloseButtonRect(self: *const Window) Rect {
        const tb = self.getTitlebarRect();
        if (tb.w <= 0 or tb.h <= 0) {
            return .{ .x = tb.x, .y = tb.y, .w = 0, .h = 0 };
        }

        const btn_size = @min(close_button_size, @max(tb.h - close_button_padding * 2, 0));
        const btn_w = @min(btn_size, tb.w);
        const btn_h = @min(btn_size, tb.h);

        const x1: i64 = @as(i64, tb.x) + @as(i64, tb.w) - @as(i64, close_button_padding) - @as(i64, btn_w);
        const y1: i64 = @as(i64, tb.y) + @divFloor(@as(i64, tb.h) - @as(i64, btn_h), 2);

        return .{
            .x = @intCast(@max(x1, @as(i64, tb.x))),
            .y = @intCast(@max(y1, @as(i64, tb.y))),
            .w = btn_w,
            .h = btn_h,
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

fn createCloseIconSurface(allocator: std.mem.Allocator) !Surface {
    var surface = try Surface.init(allocator, close_icon_bitmap[0].len, close_icon_bitmap.len, close_icon_bitmap[0].len);
    errdefer surface.deinit(allocator);

    surface.clear(colors.red);
    for (close_icon_bitmap, 0..) |row, y| {
        for (row, 0..) |pixel, x| {
            if (pixel == 'X') {
                surface.putPixel(@intCast(x), @intCast(y), colors.white);
            }
        }
    }

    return surface;
}

fn createMaximiseIconSurface(allocator: std.mem.Allocator) !Surface {
    var surface = try Surface.init(allocator, maximise_icon_bitmap[0].len, maximise_icon_bitmap.len, maximise_icon_bitmap[0].len);
    errdefer surface.deinit(allocator);

    surface.clear(colors.green);
    for (maximise_icon_bitmap, 0..) |row, y| {
        for (row, 0..) |pixel, x| {
            if (pixel == 'X') {
                surface.putPixel(@intCast(x), @intCast(y), colors.white);
            }
        }
    }

    return surface;
}

pub const WindowManager = struct {
    windows: std.ArrayList(Window) = .empty,
    dirty_rects: std.ArrayList(Rect) = .empty,
    next_window_id: u32 = 1,
    main_surface: Surface,
    framebuffer_surface: Surface,
    wallpaper_surface: Surface,
    close_icon_surface: Surface,
    maximise_icon_surface: Surface,
    taskbar_icons: [taskbar_apps.len]Surface,
    wall_paper: Rect,
    mouse_position: Point,
    screen_size: Size,
    left_button_down: bool = false,
    drag_window_id: ?u32 = null,
    drag_offset: Point = .{ .x = 0, .y = 0 },

    pub fn init() !WindowManager {
        var wallpaper_image = try Image.load(os.allocator, "wallpaper_horizon.bmp");
        defer wallpaper_image.deinit(os.allocator);
        var wallpaper_surface = try wallpaper_image.surface(os.allocator);
        errdefer wallpaper_surface.deinit(os.allocator);
        var close_icon_surface = try createCloseIconSurface(os.allocator);
        errdefer close_icon_surface.deinit(os.allocator);
        var maximise_icon_surface = try createMaximiseIconSurface(os.allocator);
        errdefer maximise_icon_surface.deinit(os.allocator);

        var taskbar_icons: [taskbar_apps.len]Surface = undefined;
        var loaded_taskbar_icons: usize = 0;
        errdefer {
            for (taskbar_icons[0..loaded_taskbar_icons]) |*icon| icon.deinit(os.allocator);
        }
        for (taskbar_apps, 0..) |app, index| {
            if (app.icon_path) |icon_path| {
                var icon_image = try Image.load(os.allocator, icon_path);
                defer icon_image.deinit(os.allocator);
                taskbar_icons[index] = try icon_image.surface(os.allocator);
            } else {
                taskbar_icons[index] = try createTerminalTaskbarIcon(os.allocator);
            }
            loaded_taskbar_icons += 1;
        }

        const buffer = try os.mapLinearFramebuffer();
        const fb_info = try os.framebufferInfo();
        var main_surface = try Surface.init(os.allocator, fb_info.width, fb_info.height, fb_info.width);
        errdefer main_surface.deinit(os.allocator);
        const framebuffer_surface = Surface.init_borrow_pixels(buffer, fb_info.width, fb_info.height, fb_info.pitch_bytes / @sizeOf(u32));
        var window_manager = WindowManager{
            .main_surface = main_surface,
            .framebuffer_surface = framebuffer_surface,
            .wallpaper_surface = wallpaper_surface,
            .close_icon_surface = close_icon_surface,
            .maximise_icon_surface = maximise_icon_surface,
            .taskbar_icons = taskbar_icons,
            .wall_paper = .{ .x = 0, .y = 0, .w = @intCast(fb_info.width), .h = @intCast(fb_info.height) },
            .mouse_position = .{ .x = @intCast(fb_info.width / 2), .y = @intCast(fb_info.height / 2) },
            .screen_size = .{ .height = fb_info.height, .width = fb_info.width },
        };

        // we start with the wallpaper as a dirty rect so that it gets drawn on the first frame
        try window_manager.dirty_rects.append(os.allocator, window_manager.wall_paper);
        return window_manager;
    }

    pub fn deinit(self: *WindowManager) void {
        self.main_surface.deinit(os.allocator);
        self.framebuffer_surface.deinit(os.allocator);
        self.wallpaper_surface.deinit(os.allocator);
        self.close_icon_surface.deinit(os.allocator);
        self.maximise_icon_surface.deinit(os.allocator);
        for (&self.taskbar_icons) |*icon| icon.deinit(os.allocator);
    }

    pub fn handleMessage(self: *WindowManager, payload_bytes: []u8, kind: Requests.Kind, allocator: std.mem.Allocator, socket: Socket) !void {
        switch (kind) {
            .CreateWindow => {
                const message = try WMProto.Common.fromBytes(Requests.CreateWindow, payload_bytes);
                try self.handleCreateWindow(message, allocator, socket);
            },
            .Damage => {
                const message = try WMProto.Common.fromBytes(Requests.Damage, payload_bytes);
                try self.handleDamage(message);
            },
        }
    }

    pub fn handleKeyEvent(self: *WindowManager, event: KeyEvent) void {
        _ = self;
        _ = event;
    }

    pub fn handleMouseEvent(self: *WindowManager, event: MouseEvent) !void {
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

        const left_pressed = event.left and !self.left_button_down;
        self.left_button_down = event.left;
        if (!event.left) {
            self.drag_window_id = null;
            return;
        }

        if (self.drag_window_id) |drag_window_id| {
            const window = self.findWindowById(drag_window_id) orelse {
                self.drag_window_id = null;
                return;
            };
            const new_position = Point{
                .x = self.mouse_position.x - self.drag_offset.x,
                .y = self.mouse_position.y - self.drag_offset.y,
            };
            if (new_position.x != window.position.x or new_position.y != window.position.y) {
                const old_frame = window.getFrameRect();
                const new_frame = Rect{
                    .x = new_position.x,
                    .y = new_position.y - titlebar_height,
                    .w = old_frame.w,
                    .h = old_frame.h,
                };
                try self.addDirtyRect(old_frame);
                try self.addDirtyRect(new_frame);
                window.position = new_position;
            }
            return;
        }

        if (!left_pressed) return;

        // we process actual click events

        if (self.getTaskbarRect().containsPoint(self.mouse_position.x, self.mouse_position.y)) {
            for (taskbar_apps, 0..) |app, index| {
                if (!self.getTaskbarButtonRect(index).containsPoint(self.mouse_position.x, self.mouse_position.y)) continue;
                os.execve(app.executable, null, null) catch |err| {
                    std.log.err("Failed to launch {s}: {s}", .{ app.executable, @errorName(err) });
                };
                break;
            }
            return;
        }

        var index = self.windows.items.len;
        while (index > 0) {
            index -= 1;
            const window = &self.windows.items[index];
            if (!window.getFrameRect().containsPoint(self.mouse_position.x, self.mouse_position.y)) continue;

            if (window.getCloseButtonRect().containsPoint(self.mouse_position.x, self.mouse_position.y)) {
                try self.closeWindowsForPid(window.owner_pid);
            } else if (window.getTitlebarRect().containsPoint(self.mouse_position.x, self.mouse_position.y)) {
                self.drag_window_id = window.id;
                self.drag_offset = .{
                    .x = self.mouse_position.x - window.position.x,
                    .y = self.mouse_position.y - window.position.y,
                };

                const popped_window = self.windows.orderedRemove(index);
                try self.windows.append(os.allocator, popped_window);
            }
            return;
        }
    }

    fn getTaskbarRect(self: *const WindowManager) Rect {
        const height: i32 = @intCast(self.screen_size.height);
        const bar_height = @min(taskbar_height, height);
        return .{
            .x = 0,
            .y = height - bar_height,
            .w = @intCast(self.screen_size.width),
            .h = bar_height,
        };
    }

    fn getTaskbarButtonRect(self: *const WindowManager, index: usize) Rect {
        const taskbar = self.getTaskbarRect();
        return .{
            .x = taskbar_button_x + @as(i32, @intCast(index)) * (taskbar_button_size + taskbar_button_gap),
            .y = taskbar.y + @divTrunc(taskbar.h - taskbar_button_size, 2),
            .w = taskbar_button_size,
            .h = taskbar_button_size,
        };
    }

    fn closeWindowsForPid(self: *WindowManager, pid: u32) !void {
        for (self.windows.items) |window| {
            if (window.owner_pid == pid) try self.addDirtyRect(window.getFrameRect());
        }

        os.kill(pid) catch |err| switch (err) {
            error.ProcessNotFound => std.log.info("Process {d} already exited; removing its windows", .{pid}),
            else => return err,
        };

        var index: usize = 0;
        while (index < self.windows.items.len) {
            if (self.windows.items[index].owner_pid == pid) {
                var removed_window = self.windows.orderedRemove(index);
                removed_window.deinit(os.allocator);
            } else {
                index += 1;
            }
        }
    }

    fn handleCreateWindow(self: *WindowManager, message: Requests.CreateWindow, allocator: std.mem.Allocator, socket: Socket) !void {
        const window = try Window.init(allocator, self.next_window_id, message.pid, message.size, message.position);
        const vaddr: usize = try os.mapBuffer(std.mem.sliceAsBytes(window.surface.pixels), message.pid);
        try self.windows.append(allocator, window);
        self.next_window_id += 1;
        sortWindows(&self.windows);
        const windowCreated: Events.WindowCreated = .{ .buffer_addr = vaddr, .buffer_len = message.size.area(), .window_id = window.id };
        try self.addDirtyRect(window.getFrameRect());
        try sendEvent(Events.WindowCreated, windowCreated, socket);
    }

    fn addDirtyRect(self: *WindowManager, rect: Rect) !void {
        if (rect.w <= 0 or rect.h <= 0) return;

        var merged = rect;
        var index: usize = 0;
        while (index < self.dirty_rects.items.len) {
            const existing = self.dirty_rects.items[index];
            if (Rect.intersect(merged, existing) == null) {
                index += 1;
                continue;
            }

            const left = @min(@as(i64, merged.x), existing.x);
            const top = @min(@as(i64, merged.y), existing.y);
            const right = @max(@as(i64, merged.x) + merged.w, @as(i64, existing.x) + existing.w);
            const bottom = @max(@as(i64, merged.y) + merged.h, @as(i64, existing.y) + existing.h);
            merged = .{
                .x = @intCast(left),
                .y = @intCast(top),
                .w = @intCast(right - left),
                .h = @intCast(bottom - top),
            };
            _ = self.dirty_rects.orderedRemove(index);
            index = 0;
        }
        try self.dirty_rects.append(os.allocator, merged);
    }

    fn handleDamage(self: *WindowManager, message: Requests.Damage) !void {
        const window = self.findWindowById(message.window_id) orelse return;
        try self.addDirtyRect(.{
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
            var wallpaper_is_covered = false;
            for (self.windows.items) |*window| {
                const cover = window.getGlobalCoordinateRect().intersect(dirty_rect) orelse continue;
                if (cover.x == dirty_rect.x and cover.y == dirty_rect.y and cover.w == dirty_rect.w and cover.h == dirty_rect.h) {
                    wallpaper_is_covered = true;
                    break;
                }
            }

            if (!wallpaper_is_covered) {
                if (self.wall_paper.intersect(dirty_rect)) |draw_rect| {
                    self.main_surface.fillRect(draw_rect, wallpaper_color);
                    self.main_surface.blit(draw_rect.x, draw_rect.y, &self.wallpaper_surface, draw_rect);
                }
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
            self.renderTaskbar(dirty_rect);
        }

        for (self.dirty_rects.items) |dirty_rect| {
            self.framebuffer_surface.blit(dirty_rect.x, dirty_rect.y, &self.main_surface, dirty_rect);
        }

        self.dirty_rects.clearRetainingCapacity();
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
        const frame = window.getFrameRect();
        if (frame.intersect(damage_rect) == null) return;
        const title_bar_rect = window.getTitlebarRect();
        self.main_surface.fillRect(title_bar_rect, titlebar_color);
        drawBevel(&self.main_surface, frame);

        const close_button = window.getCloseButtonRect();
        self.main_surface.fillRect(close_button, colors.red);
        drawButtonBevel(&self.main_surface, close_button);
        self.main_surface.blit(
            close_button.x + @divTrunc(close_button.w - @as(i32, @intCast(self.close_icon_surface.width)), 2),
            close_button.y + @divTrunc(close_button.h - @as(i32, @intCast(self.close_icon_surface.height)), 2),
            &self.close_icon_surface,
            null,
        );

        const maximise_button = window.getMaximiseRect();
        if (maximise_button.w == 0 or maximise_button.h == 0) return;
        self.main_surface.fillRect(maximise_button, colors.green);
        drawButtonBevel(&self.main_surface, maximise_button);
        self.main_surface.blit(
            maximise_button.x + @divTrunc(maximise_button.w - @as(i32, @intCast(self.maximise_icon_surface.width)), 2),
            maximise_button.y + @divTrunc(maximise_button.h - @as(i32, @intCast(self.maximise_icon_surface.height)), 2),
            &self.maximise_icon_surface,
            null,
        );
    }

    fn drawBevel(surface: *Surface, frame: Rect) void {
        surface.fillRect(.{ .x = frame.x, .y = frame.y, .w = frame.w, .h = 1 }, bevel_highlight);
        surface.fillRect(.{ .x = frame.x, .y = frame.y, .w = 1, .h = frame.h }, bevel_highlight);
        surface.fillRect(.{ .x = frame.x + 1, .y = frame.y + 1, .w = frame.w - 2, .h = 1 }, bevel_light);
        surface.fillRect(.{ .x = frame.x + 1, .y = frame.y + 1, .w = 1, .h = frame.h - 2 }, bevel_light);
        surface.fillRect(.{ .x = frame.x, .y = frame.y + frame.h - 1, .w = frame.w, .h = 1 }, bevel_shadow);
        surface.fillRect(.{ .x = frame.x + frame.w - 1, .y = frame.y, .w = 1, .h = frame.h }, bevel_shadow);
        surface.fillRect(.{ .x = frame.x + 1, .y = frame.y + frame.h - 2, .w = frame.w - 2, .h = 1 }, bevel_dark);
        surface.fillRect(.{ .x = frame.x + frame.w - 2, .y = frame.y + 1, .w = 1, .h = frame.h - 2 }, bevel_dark);
    }

    fn drawButtonBevel(surface: *Surface, button: Rect) void {
        surface.fillRect(.{ .x = button.x, .y = button.y, .w = button.w, .h = 1 }, bevel_highlight);
        surface.fillRect(.{ .x = button.x, .y = button.y, .w = 1, .h = button.h }, bevel_highlight);
        surface.fillRect(.{ .x = button.x, .y = button.y + button.h - 1, .w = button.w, .h = 1 }, bevel_shadow);
        surface.fillRect(.{ .x = button.x + button.w - 1, .y = button.y, .w = 1, .h = button.h }, bevel_shadow);
    }

    fn renderTaskbar(self: *WindowManager, damage_rect: Rect) void {
        const taskbar = self.getTaskbarRect().intersect(damage_rect) orelse return;
        self.main_surface.fillRect(taskbar, taskbar_color);
        self.main_surface.fillRect(.{
            .x = taskbar.x,
            .y = taskbar.y,
            .w = taskbar.w,
            .h = 1,
        }, taskbar_border_color);

        for (taskbar_apps, 0..) |_, index| {
            const button = self.getTaskbarButtonRect(index);
            const visible_button = button.intersect(damage_rect) orelse continue;
            self.main_surface.fillRect(visible_button, taskbar_button_color);

            const icon = Rect{
                .x = button.x + taskbar_button_padding,
                .y = button.y + taskbar_button_padding,
                .w = button.w - taskbar_button_padding * 2,
                .h = button.h - taskbar_button_padding * 2,
            };
            if (icon.intersect(damage_rect) == null) continue;
            drawTaskbarIcon(&self.main_surface, icon, &self.taskbar_icons[index]);
        }
    }

    fn drawTaskbarIcon(destination: *Surface, rect: Rect, source: *const Surface) void {
        if (source.width == 0 or source.height == 0) return;
        const width: usize = @intCast(rect.w);
        const height: usize = @intCast(rect.h);
        for (0..height) |y| {
            const source_y = y * source.height / height;
            for (0..width) |x| {
                const source_x = x * source.width / width;
                const source_index = source_y * source.stride + source_x;
                if (source_index >= source.pixels.len) continue;
                destination.putPixel(
                    rect.x + @as(i32, @intCast(x)),
                    rect.y + @as(i32, @intCast(y)),
                    source.pixels[source_index],
                );
            }
        }
    }

    fn createTerminalTaskbarIcon(allocator: std.mem.Allocator) !Surface {
        var surface = try Surface.init(allocator, 32, 32, 32);
        errdefer surface.deinit(allocator);

        const bezel = colors.rgbToU32(65, 75, 88);
        const screen = colors.rgbToU32(12, 24, 31);
        const green = colors.rgbToU32(80, 220, 140);
        surface.clear(colors.rgbToU32(24, 32, 42));
        surface.fillRect(.{ .x = 2, .y = 2, .w = 28, .h = 22 }, bezel);
        surface.fillRect(.{ .x = 4, .y = 4, .w = 24, .h = 18 }, screen);
        const font = Gfx.Font.init(.terminal8x16);
        surface.drawText(&font, 7, 5, ">_", green, null);
        surface.fillRect(.{ .x = 5, .y = 25, .w = 22, .h = 2 }, bezel);
        surface.fillRect(.{ .x = 2, .y = 28, .w = 28, .h = 2 }, bezel);
        return surface;
    }

    fn sendEvent(comptime T: type, request: T, socket: Socket) !void {
        const kind: Events.Kind = T.kind;
        const bytes = WMProto.Common.toBytes(T, &request);
        try WMProto.Common.sendMessage(&socket, @intFromEnum(kind), bytes);
    }
};
