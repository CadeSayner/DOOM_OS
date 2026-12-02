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
        client.wm_addr = wm_addr;
        client.socket = try Socket.init();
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

    // TODO make this more generic so that the client can eventually just poll the socket itself, like
    // maybe it returns something else, like the terminal emulator needs to be able to deal with this shit on a case by case basis
    // maybe leave this here for other consumers but at least for the terminal emulator a stronger lib is needed
    pub fn handleEvent(self: *Client, allocator: std.mem.Allocator) !void {
        const msg = try WMProtocol.Common.receiveMessage(&self.socket, allocator);
        defer allocator.free(msg.payload);

        switch (std.enums.fromInt(Events.Kind, msg.header.kind) orelse return error.UnsupportedEvent) {
            .Resize => {
                const message = try WMProtocol.Common.fromBytes(Events.Resize, msg.payload);
                _ = message;
            },
        }
    }
};
