const os = @import("doom_os");
const std = @import("std");

pub const std_options: std.Options = .{
    .logFn = os.logFn,
};

pub const Client = @import("client.zig").Client;
pub const CApi = @import("c_api.zig");

export fn createClient(wm_addr: [*:0]const u8) CApi.WmClient {
    return CApi.createClient(wm_addr);
}

export fn destroyClient(client: CApi.WmClient) void {
    CApi.destroyClient(client);
}

export fn sendCreateWindowMessage(client: CApi.WmClient, msg: CApi.CreateWindow) c_int {
    return CApi.sendCreateWindowMessage(client, msg);
}

export fn sendDamageMessage(client: CApi.WmClient, msg: CApi.Damage) c_int {
    return CApi.sendDamageMessage(client, msg);
}

export fn nextClientEvent(client: CApi.WmClient, event: *CApi.WmEvent) c_int {
    return CApi.nextClientEvent(client, event);
}
