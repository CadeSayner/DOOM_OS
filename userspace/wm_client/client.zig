const WMProtocol = @import("wm_proto");
const Header = WMProtocol.Common.Header;
const Kind = WMProtocol.Common.Kind;
const Events = WMProtocol.Events;
const Socket = @import("doom_os").Socket;
const std = @import("std");

pub const Client = struct {
    socket: Socket,
    wm_addr: []const u8,

    // creates a heap allocated client, the caller owns this memory it must call deinit when done with it
    // the client owns the socket and is responsible for closing it
    pub fn create(allocator: std.mem.Allocator, wm_addr: []const u8) !*Client {
        const client = try allocator.create(Client);
        client.wm_addr = wm_addr;
        client.socket = .{};
        client.socket.connect(wm_addr);
        return client;
    }

    pub fn deinit(self: *Client, allocator: std.mem.Allocator) void {
        try self.socket.close();
        allocator.destroy(self) catch {};
    }

    pub fn sendRequest(self: *Client, comptime T: type, request: T) !void {
        const bytes = WMProtocol.Common.toBytes(T, request);
        try self.socket.writeAll(bytes);
    }

    pub fn handleEvent(self: *Client, allocator: std.mem.Allocator) !void {
        // read header bytes
        var headerBytes: [@sizeOf(Header)]u8 = undefined;
        const bytes_read = try self.socket.readFull(&headerBytes);
        if (bytes_read < headerBytes.len) {
            std.log.err("Socket hung up while reading header", .{});
            return error.SocketHungUp;
        }
        const header = try WMProtocol.Common.fromBytes(Header, headerBytes);

        // read payload bytes
        const payload_bytes: []u8 = allocator.alloc(u8, header.payload_length);
        const payload_bytes_read = try self.socket.readFull(payload_bytes);
        if (payload_bytes_read < payload_bytes.len) {
            std.log.err("Socket hung up while reading message paylod", .{});
        }

        // switch on kind and dispatch handlers
        switch (@as(Kind, @enumFromInt(header.kind))) {
            .Resize => {
                // handle create window
                const message = WMProtocol.Common.fromBytes(Events.Resize, payload_bytes);
                // we will actually call the handler for this specific message
                _ = message;
            },
        }
    }
};
