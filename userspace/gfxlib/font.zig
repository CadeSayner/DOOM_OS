const gfxlib = @import("root.zig");
const Color = gfxlib.Color;
const Surface = gfxlib.Surface;

pub const BitmapFont = struct {
    glyph_width: u32,
    glyph_height: u32,
    glyph_data: []const u8,
    first_char: u8,
    num_glyphs: u32,

    pub fn init(
        glyph_width: u32,
        glyph_height: u32,
        glyph_data: []const u8,
        first_char: u8,
        num_glyphs: u32,
    ) BitmapFont {
        return .{
            .glyph_width = glyph_width,
            .glyph_height = glyph_height,
            .glyph_data = glyph_data,
            .first_char = first_char,
            .num_glyphs = num_glyphs,
        };
    }

    pub fn drawChar(
        self: *const BitmapFont,
        dst: *Surface,
        x: i32,
        y: i32,
        ch: u8,
        fg: Color,
        bg: ?Color,
    ) void {
        if (ch < self.first_char) return;
        const index: u32 = @intCast(ch - self.first_char);
        if (index >= self.num_glyphs) return;

        const bytes_per_row: usize = self.glyph_width / 8 + @as(usize, @intFromBool(self.glyph_width % 8 != 0));
        if (bytes_per_row == 0 or self.glyph_height > self.glyph_data.len / bytes_per_row) return;
        const bytes_per_glyph = bytes_per_row * @as(usize, self.glyph_height);
        if (bytes_per_glyph == 0 or index >= self.glyph_data.len / bytes_per_glyph) return;
        const glyph_start: usize = @as(usize, index) * bytes_per_glyph;

        var gy: u32 = 0;
        while (gy < self.glyph_height) : (gy += 1) {
            const row_start = glyph_start + @as(usize, gy) * bytes_per_row;
            var gx: u32 = 0;
            while (gx < self.glyph_width) : (gx += 1) {
                const row_byte = self.glyph_data[row_start + gx / 8];
                const bit_mask: u8 = @as(u8, 1) << @intCast(7 - gx % 8);
                const px: i32 = x + @as(i32, @intCast(gx));
                const py: i32 = y + @as(i32, @intCast(gy));

                if ((row_byte & bit_mask) != 0) {
                    dst.putPixel(px, py, fg);
                } else if (bg) |bg_color| {
                    dst.putPixel(px, py, bg_color);
                }
            }
        }
    }

    pub fn drawText(
        self: *const BitmapFont,
        dst: *Surface,
        x: i32,
        y: i32,
        text: []const u8,
        fg: Color,
        bg: ?Color,
    ) void {
        var cursor_x: i32 = x;
        for (text) |ch| {
            self.drawChar(dst, cursor_x, y, ch, fg, bg);
            cursor_x += @as(i32, @intCast(self.glyph_width));
        }
    }
};