const gfxlib = @import("root.zig");
const Color = gfxlib.Color;
const Rect = gfxlib.Rect;

pub const Surface = struct {
    pixels: []volatile Color,
    width: u32,
    height: u32,
    stride: u32,

    pub fn init(pixels: []volatile u32, width: u32, height: u32, stride: u32) Surface {
        return .{ .pixels = pixels, .width = width, .height = height, .stride = stride };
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

    pub fn blit(self: *Surface, dst_x: i32, dst_y: i32, src: *const Surface, src_rect: ?Rect) void {
        const sr: Rect = src_rect orelse .{ .x = 0, .y = 0, .w = @intCast(src.width), .h = @intCast(src.height) };

        if (sr.w <= 0 or sr.h <= 0) return;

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
