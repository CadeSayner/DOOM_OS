pub const WindowId = u32;

pub const Point = extern struct {
    x: i32,
    y: i32,
};

pub const Size = extern struct {
    width: u32,
    height: u32,

    pub fn area(self: *const Size) u32 {
        return self.width * self.height;
    }
};

pub const Header = extern struct {
    kind: u16,
    reserved: u16 = 0,
    payload_length: u32,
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

pub const ReceivedMessage = struct {
    header: Header,
    payload: []u8,
};

pub fn sendMessage(socket: anytype, kind: u16, payload: []const u8) !void {
    const header: Header = .{
        .kind = kind,
        .payload_length = @intCast(payload.len),
    };
    try socket.writeAll(toBytes(Header, &header));
    try socket.writeAll(payload);
}

pub fn receiveMessage(socket: anytype, allocator: std.mem.Allocator) !ReceivedMessage {
    var headerBytes: [@sizeOf(Header)]u8 = undefined;
    const bytes_read = try socket.readFull(&headerBytes);
    if (bytes_read < headerBytes.len) {
        std.log.err("Socket hung up while reading header", .{});
        return error.SocketHungUp;
    }
    const header = try fromBytes(Header, &headerBytes);

    const payload_bytes: []u8 = try allocator.alloc(u8, header.payload_length);
    const payload_bytes_read = try socket.readFull(payload_bytes);
    if (payload_bytes_read < payload_bytes.len) {
        std.log.err("Socket hung up while reading message payload", .{});
        allocator.free(payload_bytes);
        return error.SocketHungUp;
    }

    return .{
        .header = header,
        .payload = payload_bytes,
    };
}
