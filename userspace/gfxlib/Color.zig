pub const Color = u32;

pub const black: Color = rgbToU32(0, 0, 0);
pub const white: Color = rgbToU32(255, 255, 255);
pub const red: Color = rgbToU32(255, 0, 0);
pub const green: Color = rgbToU32(0, 255, 0);
pub const blue: Color = rgbToU32(0, 0, 255);
pub const yellow: Color = rgbToU32(255, 255, 0);
pub const cyan: Color = rgbToU32(0, 255, 255);
pub const magenta: Color = rgbToU32(255, 0, 255);

pub fn rgbToU32(r: u8, g: u8, b: u8) Color {
    return (@as(Color, r) << 16) | (@as(Color, g) << 8) | @as(Color, b);
}
