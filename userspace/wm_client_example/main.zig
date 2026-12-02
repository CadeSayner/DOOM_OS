const Client = @import("wm_client").Client;
const Requests = @import("wm_proto").Requests;
const os = @import("doom_os");
const std = @import("std");

const max_retry = 5;

pub const std_options: std.Options = .{
    .logFn = os.logFn,
};

export fn main() c_int {
    var attempts: u16 = 0;
    var client: *Client = undefined;
    var success: bool = false;
    while (attempts < max_retry) : (attempts += 1) {
        client = Client.create(os.allocator, "/dev/wm") catch {
            os.sleep(1000) catch {};
            continue;
        };
        success = true;
        break;
    }
    if (!success) {
        std.log.err("Could not connect to the window manager", .{});
        return 1;
    }
    defer client.deinit(os.allocator);
    const createMsg: Requests.CreateWindow = .{
        .position = .{ .x = 0, .y = 0 },
        .size = .{ .width = 400, .height = 400 },
        .pid = os.getpid() catch {
            std.log.err("Somehow this process doesnt exist, very interesting lol", .{});
            return -1;
        },
    };
    client.sendRequest(Requests.CreateWindow, createMsg) catch |err| {
        std.log.err("Failed to send create window request: {s}", .{@errorName(err)});
        return 1;
    };

    std.log.info("Successfully connected to the window manager server", .{});
    return 0;
}
