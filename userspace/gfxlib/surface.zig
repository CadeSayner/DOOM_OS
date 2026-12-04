const gfxlib = @import("root.zig");
const Color = gfxlib.Color;
const Rect = gfxlib.Rect;
const Font = @import("font.zig").Font;
const std = @import("std");

pub const Surface = struct {
    pixels: []Color,
    width: u32,
    height: u32,
    stride: u32,
    own_pixels: bool = false,

    // in this case we borrow the pixels from some other owner for example the linear framebuffer dont use this except when necessary
    pub fn init_borrow_pixels(pixels: []Color, width: u32, height: u32, stride: u32) Surface {
        return .{ .pixels = pixels, .width = width, .height = height, .stride = stride, .own_pixels = false };
    }

    // surfaces created this way own their own pixel buffer and free it when deinit is called
    pub fn init(allocator: std.mem.Allocator, width: u32, height: u32, stride: u32) !Surface {
        const pixel_buffer: []Color = try allocator.alloc(Color, height * width);
        return .{
            .pixels = pixel_buffer,
            .width = width,
            .height = height,
            .stride = stride,
            .own_pixels = true,
        };
    }

    pub fn deinit(self: *Surface, allocator: std.mem.Allocator) void {
        if (!self.own_pixels) return;
        const raw: [*]Color = @ptrCast(@alignCast(self.pixels.ptr));
        allocator.free(raw[0..self.pixels.len]);
        self.pixels = &.{};
        self.own_pixels = false;
    }

    pub fn putPixel(self: *Surface, x: i32, y: i32, color: Color) void {
        if (x < 0 or y < 0) return;
        const ux: u32 = @intCast(x);
        const uy: u32 = @intCast(y);

        if (ux >= self.width or uy >= self.height) return;
        const idx: usize = @as(usize, uy) * @as(usize, self.stride) + @as(usize, ux);
        if (idx < self.pixels.len) {
            self.pixels[idx] = color;
        }
    }

    pub fn clear(self: *Surface, color: Color) void {
        var y: u32 = 0;
        while (y < self.height) : (y += 1) {
            const row_start = @as(usize, y) * @as(usize, self.stride);
            const row_end = row_start + @as(usize, self.width);
            if (row_end <= self.pixels.len) {
                for (self.pixels[row_start..row_end]) |*pixel| pixel.* = color;
            }
        }
    }

    pub fn fillRect(self: *Surface, rect: Rect, color: Color) void {
        if (rect.w <= 0 or rect.h <= 0) return;
        const x0: i32 = @max(rect.x, 0);
        const y0: i32 = @max(rect.y, 0);
        const x1: i32 = @min(rect.x + rect.w, @as(i32, @intCast(self.width)));
        const y1: i32 = @min(rect.y + rect.h, @as(i32, @intCast(self.height)));
        if (x0 >= x1 or y0 >= y1) return;

        var y: usize = @intCast(y0);
        const end_y: usize = @intCast(y1);
        const start_x: usize = @intCast(x0);
        const end_x: usize = @intCast(x1);
        const stride: usize = @as(usize, self.stride);

        while (y < end_y) : (y += 1) {
            const row_offset = y * stride;
            for (self.pixels[row_offset + start_x .. row_offset + end_x]) |*pixel| pixel.* = color;
        }
    }

    pub fn drawRect(self: *Surface, rect: Rect, thickness: u32, color: Color) void {
        if (rect.w <= 0 or rect.h <= 0 or thickness == 0) return;
        const t: i32 = @intCast(thickness);

        self.fillRect(.{ .x = rect.x, .y = rect.y, .w = rect.w, .h = t }, color);
        self.fillRect(.{ .x = rect.x, .y = rect.y + rect.h - t, .w = rect.w, .h = t }, color);

        const inner_h = rect.h - 2 * t;
        if (inner_h > 0) {
            self.fillRect(.{ .x = rect.x, .y = rect.y + t, .w = t, .h = inner_h }, color);
            self.fillRect(.{ .x = rect.x + rect.w - t, .y = rect.y + t, .w = t, .h = inner_h }, color);
        }
    }

    pub fn drawChar(
        self: *Surface,
        font: *const Font,
        x: i32,
        y: i32,
        ch: u8,
        fg: Color,
        bg: ?Color,
    ) void {
        if (ch < font.first_char) return;
        const index: u32 = @intCast(ch - font.first_char);
        if (index >= font.num_glyphs) return;

        const bytes_per_row: usize = font.glyph_width / 8 + @as(usize, @intFromBool(font.glyph_width % 8 != 0));
        if (bytes_per_row == 0 or font.glyph_height > font.glyph_data.len / bytes_per_row) return;
        const bytes_per_glyph = bytes_per_row * @as(usize, font.glyph_height);
        if (bytes_per_glyph == 0 or index >= font.glyph_data.len / bytes_per_glyph) return;
        const glyph_start: usize = @as(usize, index) * bytes_per_glyph;

        var gy: u32 = 0;
        while (gy < font.glyph_height) : (gy += 1) {
            const row_start = glyph_start + @as(usize, gy) * bytes_per_row;
            var gx: u32 = 0;
            while (gx < font.glyph_width) : (gx += 1) {
                const row_byte = font.glyph_data[row_start + gx / 8];
                const bit_mask: u8 = @as(u8, 1) << @intCast(7 - gx % 8);
                const px: i32 = x + @as(i32, @intCast(gx));
                const py: i32 = y + @as(i32, @intCast(gy));

                if ((row_byte & bit_mask) != 0) {
                    self.putPixel(px, py, fg);
                } else if (bg) |bg_color| {
                    self.putPixel(px, py, bg_color);
                }
            }
        }
    }

    pub fn drawText(
        self: *Surface,
        font: *const Font,
        x: i32,
        y: i32,
        text: []const u8,
        fg: Color,
        bg: ?Color,
    ) void {
        var cursor_x: i32 = x;
        for (text) |ch| {
            self.drawChar(font, cursor_x, y, ch, fg, bg);
            cursor_x += @as(i32, @intCast(font.glyph_width));
        }
    }

    pub fn blit(self: *Surface, dst_x: i32, dst_y: i32, src: *const Surface, src_rect: ?Rect) void {
        const sr: Rect = src_rect orelse .{ .x = 0, .y = 0, .w = @intCast(src.width), .h = @intCast(src.height) };

        if (sr.w <= 0 or sr.h <= 0) return;

        if (self.pixels.ptr != src.pixels.ptr and sr.x >= 0 and sr.y >= 0 and dst_x >= 0 and dst_y >= 0 and
            @as(i64, sr.x) + sr.w <= src.width and @as(i64, sr.y) + sr.h <= src.height and
            @as(i64, dst_x) + sr.w <= self.width and @as(i64, dst_y) + sr.h <= self.height)
        {
            const copy_width: usize = @intCast(sr.w);
            const src_x: usize = @intCast(sr.x);
            const dst_x_offset: usize = @intCast(dst_x);
            var row: usize = 0;
            while (row < sr.h) : (row += 1) {
                const src_start = (@as(usize, @intCast(sr.y)) + row) * src.stride + src_x;
                const dst_start = (@as(usize, @intCast(dst_y)) + row) * self.stride + dst_x_offset;
                @memcpy(self.pixels[dst_start..][0..copy_width], src.pixels[src_start..][0..copy_width]);
            }
            return;
        }

        var sy: i32 = 0;
        while (sy < sr.h) : (sy += 1) {
            const src_y = sr.y + sy; // the y coordinate of the start of the rectangle
            const out_y = dst_y + sy;

            if (src_y < 0 or src_y >= @as(i32, @intCast(src.height))) continue;
            if (out_y < 0 or out_y >= @as(i32, @intCast(self.height))) continue;

            var sx: i32 = 0;
            while (sx < sr.w) : (sx += 1) {
                const src_x = sr.x + sx;
                const out_x = dst_x + sx;
                if (src_x < 0 or src_x >= @as(i32, @intCast(src.width))) continue;
                if (out_x < 0 or out_x >= @as(i32, @intCast(self.width))) continue;

                const s_idx = @as(usize, @intCast(src_y)) * @as(usize, src.stride) + @as(usize, @intCast(src_x));
                const d_idx = @as(usize, @intCast(out_y)) * @as(usize, self.stride) + @as(usize, @intCast(out_x));
                self.pixels[d_idx] = src.pixels[s_idx];
            }
        }
    }
};
