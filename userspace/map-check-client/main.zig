const std = @import("std");
const os = @import("doom_os");

fn run() !void {
    const fd = try os.socket();
    while (true) {
        os.connect(fd, "map-check") catch |err| {
            if (err != error.ConnectionRefused) return err;
            try os.sleep(20);
            continue;
        };
        break;
    }
    var pid_bytes: [4]u8 = undefined;
    if (try os.readFull(fd, &pid_bytes) != 4) return error.ShortRead;
    const pid = std.mem.readInt(u32, &pid_bytes, .little);
    if (pid == try os.getpid()) return error.BadPid;
    const start = std.mem.alignForward(usize, try os.programBreak(), 4096);
    try os.setProgramBreak(start + 8192);
    const ptr: [*]u8 = @ptrFromInt(start + 7);
    const bytes = ptr[0..4098];
    if (os.mapBuffer(bytes, 0xffffffff)) |_| return error.MissingPidAccepted else |err| {
        if (err != error.ProcessNotFound) return err;
    }
    if (os.mapBuffer(bytes[0..0], pid)) |_| return error.EmptyAccepted else |err| {
        if (err != error.InvalidArgument) return err;
    }
    const bad: [*]u8 = @ptrFromInt(0x70000000);
    if (os.mapBuffer(bad[0..1], pid)) |_| return error.BadAddressAccepted else |err| {
        if (err != error.BadAddress) return err;
    }
    const fb = try os.framebuffer();
    const fb_bytes: [*]u8 = @ptrCast(fb);
    if (os.mapBuffer(fb_bytes[0..1], pid)) |_| return error.FramebufferAccepted else |err| {
        if (err != error.BadAddress) return err;
    }
    const address = try os.mapBuffer(bytes, pid);
    if (bytes[0] != 0 or bytes[4096] != 0) return error.LazyPagesNotZero;
    const local_addr = try os.mapBuffer(bytes, try os.getpid());
    const alias: [*]u8 = @ptrFromInt(local_addr);
    bytes[0] = 42;
    bytes[4096] = 43;
    if (alias[0] != 42 or alias[4096] != 43) return error.SelfMapFailed;
    var address_bytes: [4]u8 = undefined;
    std.mem.writeInt(u32, &address_bytes, @intCast(address), .little);
    try os.writeAll(fd, &address_bytes);
    var ack: [1]u8 = undefined;
    if (try os.readFull(fd, &ack) != 1 or ack[0] != 1) return error.BadAck;
    if (bytes[0] != 55 or bytes[4096] != 56) return error.SharingFailed;
    try os.writeAll(fd, "d");
    if (try os.read(fd, &ack) != 0) return error.ExpectedEof;
    try os.close(fd);
    try os.writeAll(1, "[map-check] source PASS\n");
}

export fn main() c_int {
    run() catch |err| {
        var buffer: [128]u8 = undefined;
        const msg = std.fmt.bufPrint(&buffer, "[map-check] source FAIL {s}\n", .{@errorName(err)}) catch return 1;
        os.writeAll(1, msg) catch return 1;
        return 1;
    };
    return 0;
}
