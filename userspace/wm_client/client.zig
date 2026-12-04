const WMProtocol = @import("wm_proto");
const Header = WMProtocol.Common.Header;
const Events = WMProtocol.Events;
const Requests = WMProtocol.Requests;
const Socket = @import("doom_os").Socket;
const std = @import("std");

pub const Client = struct {
    socket: Socket,
    wm_addr: []const u8,

    // creates a heap allocated client, the caller owns this memory it must call deinit when done with it
    // the client owns the socket and is responsible for closing it
    pub fn create(allocator: std.mem.Allocator, wm_addr: []const u8) !*Client {
        const client = try allocator.create(Client);
        errdefer allocator.destroy(client);
        client.wm_addr = wm_addr;
        client.socket = try Socket.init();
        errdefer client.socket.close() catch {};
        try client.socket.connect(wm_addr);
        return client;
    }

    pub fn deinit(self: *Client, allocator: std.mem.Allocator) void {
        self.socket.close() catch {};
        allocator.destroy(self);
    }

    pub fn sendRequest(self: *Client, comptime T: type, request: T) !void {
        const kind: Requests.Kind = T.kind;
        const bytes = WMProtocol.Common.toBytes(T, &request);
        try WMProtocol.Common.sendMessage(&self.socket, @intFromEnum(kind), bytes);
    }

    pub const Event = union(Events.Kind) {
        Resize: Events.Resize,
        WindowCreated: Events.WindowCreated,
    };

    pub fn nextEvent(self: *Client, allocator: std.mem.Allocator) !Event {
        const msg = try WMProtocol.Common.receiveMessage(self.socket, allocator);
        defer allocator.free(msg.payload);

        return switch (std.enums.fromInt(Events.Kind, msg.header.kind) orelse return error.UnsupportedEvent) {
            .WindowCreated => .{ .WindowCreated = try WMProtocol.Common.fromBytes(Events.WindowCreated, msg.payload) },
            .Resize => .{ .Resize = try WMProtocol.Common.fromBytes(Events.Resize, msg.payload) },
        };
    }
};
