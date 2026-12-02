pub const WindowId = u32;
pub const Point = struct {
    x: i32,
    y: i32,
};

pub const Size = struct {
    width: i32,
    height: i32,
};

pub const Header = struct {
    kind: u16, 
    payload_length: u32,
};

pub const Kind = enum(u16) {
    CreateWindow,
    Resize,
};

const std = @import("std");

pub fn toBytes(comptime T: type, value: *const T) []const u8 {
    return std.mem.asBytes(value);
}

pub fn fromBytes(comptime T: type, bytes: []const u8) !T {
    if (bytes.len < @sizeOf(T)) return error.BufferTooSmall;
    var out: T = undefined;
    @memcpy(std.mem.asBytes(&out), bytes[0..@sizeOf(T)]);
    return out;
}