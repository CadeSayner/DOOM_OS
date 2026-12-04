pub const Surface = @import("surface.zig").Surface;
pub const Font = @import("font.zig").Font;
pub const FontType = @import("font.zig").FontType;
pub const TopDownBmp32 = @import("bmp32.zig");
pub const Image = @import("image.zig").Image;
pub const colors = @import("Color.zig");

pub const Color = colors.Color;
pub const Rect = struct {
    x: i32,
    y: i32,
    w: i32,
    h: i32,
};
