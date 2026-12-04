const Client = @import("client.zig").Client;
const os = @import("doom_os");
const std = @import("std");
const WmProto = @import("wm_proto");

pub const std_options: std.Options = .{
    .logFn = os.logFn,
};

pub const WmClient = extern struct {
    handle: ?*anyopaque,
};

pub const WmEvent = extern struct {
    kind: u16,
    buffer_addr: usize,
    buffer_len: usize,
    window_id: u32,
};

pub const CreateWindow = WmProto.Requests.CreateWindow;
pub const Damage = WmProto.Requests.Damage;

pub fn createClient(wm_addr: [*:0]const u8) WmClient {
    const addr = std.mem.span(wm_addr);
    const client = Client.create(os.allocator, addr) catch |err| {
        std.log.err("Failed to create window manager client: {s}", .{@errorName(err)});
        return .{ .handle = null };
    };
    return .{ .handle = client };
}

pub fn destroyClient(client: WmClient) void {
    const client_ptr: *Client = @ptrCast(@alignCast(client.handle orelse return));
    client_ptr.deinit(os.allocator);
}

pub fn sendCreateWindowMessage(client: WmClient, msg: CreateWindow) c_int {
    const client_ptr: *Client = @ptrCast(@alignCast(client.handle orelse {
        std.log.err("Cannot send create window request with an invalid client", .{});
        return -1;
    }));
    client_ptr.sendRequest(WmProto.Requests.CreateWindow, msg) catch |err| {
        std.log.err("Failed to send create window request: {s}", .{@errorName(err)});
        return -1;
    };
    return 0;
}

pub fn sendDamageMessage(client: WmClient, msg: Damage) c_int {
    const client_ptr: *Client = @ptrCast(@alignCast(client.handle orelse {
        std.log.err("Cannot send damage request with an invalid client", .{});
        return -1;
    }));
    client_ptr.sendRequest(WmProto.Requests.Damage, msg) catch |err| {
        std.log.err("Failed to send damage request: {s}", .{@errorName(err)});
        return -1;
    };
    return 0;
}

pub fn nextClientEvent(client: WmClient, event: *WmEvent) c_int {
    const client_ptr: *Client = @ptrCast(@alignCast(client.handle orelse {
        std.log.err("Cannot receive window manager event with an invalid client", .{});
        return -1;
    }));
    const received = client_ptr.nextEvent(os.allocator) catch |err| {
        std.log.err("Failed to receive window manager event: {s}", .{@errorName(err)});
        return -1;
    };

    event.* = .{
        .kind = @intFromEnum(std.meta.activeTag(received)),
        .buffer_addr = 0,
        .buffer_len = 0,
        .window_id = 0,
    };
    switch (received) {
        .WindowCreated => |created| {
            event.buffer_addr = created.buffer_addr;
            event.buffer_len = created.buffer_len;
            event.window_id = created.window_id;
        },
        .Resize => {},
    }
    return 0;
}
