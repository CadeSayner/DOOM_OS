pub const Surface = @import("surface.zig").Surface;
pub const Font = @import("font.zig").Font;
pub const FontType = @import("font.zig").FontType;
pub const TopDownBmp32 = @import("bmp32.zig");
pub const Image = @import("image.zig").Image;
pub const colors = @import("Color.zig");
const std = @import("std");
pub const Color = colors.Color;
pub const Rect = struct {
    x: i32,
    y: i32,
    w: i32,
    h: i32,

    pub fn containsPoint(self: Rect, px: i32, py: i32) bool {
        if (self.w <= 0 or self.h <= 0) return false;

        const x1: i64 = self.x;
        const y1: i64 = self.y;
        const x2: i64 = x1 + self.w;
        const y2: i64 = y1 + self.h;
        const x: i64 = px;
        const y: i64 = py;

        return x >= x1 and x < x2 and y >= y1 and y < y2;
    }

    pub fn intersect(a: Rect, b: Rect) ?Rect {
        if (a.w <= 0 or a.h <= 0 or b.w <= 0 or b.h <= 0) return null;

        const a_x1: i64 = a.x;
        const a_y1: i64 = a.y;
        const a_x2: i64 = a_x1 + a.w;
        const a_y2: i64 = a_y1 + a.h;

        const b_x1: i64 = b.x;
        const b_y1: i64 = b.y;
        const b_x2: i64 = b_x1 + b.w;
        const b_y2: i64 = b_y1 + b.h;

        const x1 = @max(a_x1, b_x1);
        const y1 = @max(a_y1, b_y1);
        const x2 = @min(a_x2, b_x2);
        const y2 = @min(a_y2, b_y2);

        if (x2 <= x1 or y2 <= y1) return null;

        const w_64 = x2 - x1;
        const h_64 = y2 - y1;
        if (w_64 > std.math.maxInt(i32) or h_64 > std.math.maxInt(i32)) return null;

        return .{
            .x = @intCast(x1),
            .y = @intCast(y1),
            .w = @intCast(w_64),
            .h = @intCast(h_64),
        };
    }
};
