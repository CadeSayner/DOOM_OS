const Client = @import("client.zig").Client;
const os = @import("doom_os");
const std = @import("std");
const WmProto = @import("wm_proto");

pub const WmClient = extern struct {
    handle: ?*anyopaque,
};

export fn createClient(wm_addr: [*:0]const u8) WmClient {
    const addr = std.mem.span(wm_addr);
    const client = Client.create(os.allocator, addr);
    return .{ .handle = client };
}

export fn sendCreateWindowMessage(client: WmClient, msg: WmProto.Requests.CreateWindow) void {
    const client_ptr = @as(*Client, @ptrCast(client.handle orelse return));
    client_ptr.sendRequest(WmProto.Requests.CreateWindow, msg) catch |err| {
        std.log.err("Failed to send create window request: {s}", .{@errorName(err)});
    };
}
