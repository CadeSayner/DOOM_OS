pub const FontType = enum {
    font8x8,
    terminal8x16,
};

pub const Font = struct {
    glyph_width: u32,
    glyph_height: u32,
    glyph_data: []const u8,
    first_char: u8,
    num_glyphs: u32,

    pub fn init(font_type: FontType) Font {
        return switch (font_type) {
            .font8x8 => .{
                .glyph_width = 8,
                .glyph_height = 8,
                .glyph_data = @embedFile("assets/font8x8.bin"),
                .first_char = 0,
                .num_glyphs = 128,
            },
            .terminal8x16 => .{
                .glyph_width = 8,
                .glyph_height = 16,
                .glyph_data = @embedFile("assets/terminal8x16.bin"),
                .first_char = 0,
                .num_glyphs = 128,
            },
        };
    }
};
