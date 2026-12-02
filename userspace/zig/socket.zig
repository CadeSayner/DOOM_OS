const os = @import("os.zig");

/// Owns one socket descriptor. Do not copy a Socket after creating it.
pub const Socket = struct {
    fd: os.Fd,

    pub fn init() os.Error!Socket {
        return .{ .fd = try os.socket() };
    }

    pub fn bind(self: *const Socket, address: []const u8) os.Error!void {
        try os.bind(self.fd, address);
    }

    pub fn listen(self: *const Socket) os.Error!void {
        try os.listen(self.fd);
    }

    pub fn accept(self: *const Socket) os.Error!Socket {
        return .{ .fd = try os.accept(self.fd) };
    }

    pub fn connect(self: *const Socket, address: []const u8) os.Error!void {
        try os.connect(self.fd, address);
    }

    pub fn read(self: *const Socket, buffer: []u8) os.Error!usize {
        return os.read(self.fd, buffer);
    }

    /// Returns fewer bytes than requested only on EOF.
    pub fn readFull(self: *const Socket, buffer: []u8) os.Error!usize {
        return os.readFull(self.fd, buffer);
    }

    pub fn write(self: *const Socket, bytes: []const u8) os.Error!usize {
        return os.write(self.fd, bytes);
    }

    pub fn writeAll(self: *const Socket, bytes: []const u8) error{WriteFailed}!void {
        try os.writeAll(self.fd, bytes);
    }

    pub fn close(self: *Socket) os.Error!void {
        try os.close(self.fd);
        self.fd = -1;
    }
};
