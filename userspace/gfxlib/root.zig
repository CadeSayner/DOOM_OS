pub const Surface = @import("surface.zig").Surface;
pub const BitmapFont = @import("font.zig").BitmapFont;
pub const TopDownBmp32 = @import("bmp32.zig");
pub const Image = @import("image.zig").Image;

pub const Color = u32;
pub const Rect = struct {
    x: i32,
    y: i32,
    w: i32,
    h: i32,
};
