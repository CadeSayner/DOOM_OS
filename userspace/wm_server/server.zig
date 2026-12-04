const WindowManager = @import("window_manager.zig").WindowManager;
const std = @import("std");
const os = @import("doom_os");
const WMProtocol = @import("wm_proto");
const Header = WMProtocol.Common.Header;
const Requests = WMProtocol.Requests;
const Socket = os.Socket;
const PollList = std.ArrayList(os.PollFd);
const ClientList = std.ArrayList(os.Socket);
const KeyEvent = os.KeyEvent;
const MouseEvent = os.MouseEvent;

const max_concurrent_polls = 4096;
const target_frame_rate = 60;
const frame_interval_ms = 1000 / 60;

pub const WMServer = struct {
    window_manager: WindowManager,

    pub fn init() !WMServer {
        return .{
            .window_manager = try WindowManager.init(),
        };
    }

    pub fn deinit(self: *WMServer) void {
        self.window_manager.deinit();
    }

    pub fn run(self: *WMServer) !void {
        var poll_fds = PollList.empty;
        var client_sockets = ClientList.empty;

        // first we need to create the listening socket
        var listening_socket = try getListener();
        defer listening_socket.close() catch {}; // this is bad because if we crash we will never close the socket and it will be left in a bad state

        const keyboard_file = try os.open("dev/input", 0);
        const mouse_file = try os.open("dev/mouse", 0);

        var next_frame_tick: u32 = os.processUptime();

        while (true) {
            poll_fds.clearRetainingCapacity();

            // add the listening socket first
            try poll_fds.append(os.allocator, .{ .fd = listening_socket.fd, .events = .{ .readable = true } });

            // then the keyboard and mouse input character device files
            try poll_fds.append(os.allocator, .{ .fd = keyboard_file, .events = .{ .readable = true } });
            try poll_fds.append(os.allocator, .{ .fd = mouse_file, .events = .{ .readable = true } });

            for (client_sockets.items) |client_socket| {
                try poll_fds.append(os.allocator, .{ .fd = client_socket.fd, .events = .{ .readable = true } });
            }

            const now = os.processUptime();
            if (now <= next_frame_tick) {
                const poll_timeout = next_frame_tick - now;
                _ = try os.poll(poll_fds.items, poll_timeout);

                // okay we have woken up with an event
                if (poll_fds.items[0].revents.readable) {
                    // we have a new client socket!!
                    const new_client_socket = try listening_socket.accept();
                    try client_sockets.append(os.allocator, new_client_socket);
                }

                if (poll_fds.items[1].revents.readable) {
                    // read keyboard event
                    const kbuf: []u8 = try os.allocator.alloc(u8, @sizeOf(KeyEvent));
                    const read = try os.read(keyboard_file, kbuf);

                    if (read == @sizeOf(KeyEvent)) {
                        const key_event = std.mem.bytesToValue(KeyEvent, kbuf);
                        // handle key_event
                        self.window_manager.handleKeyEvent(key_event);
                    }
                }

                if (poll_fds.items[2].revents.readable) {
                    const mbuf: []u8 = try os.allocator.alloc(u8, @sizeOf(MouseEvent));
                    const read = try os.read(mouse_file, mbuf);

                    if (read == @sizeOf(MouseEvent)) {
                        const mouse_event = std.mem.bytesToValue(MouseEvent, mbuf);
                        try self.window_manager.handleMouseEvent(mouse_event);
                    }
                }

                if (poll_fds.items.len >= 3) {
                    // indices are collected in ascending order and removed after the loop
                    var disconnected = std.ArrayList(usize).empty;
                    defer disconnected.deinit(os.allocator);

                    for (poll_fds.items[3..], 0..) |client_pfd, i| {
                        if (client_pfd.revents.readable) {
                            // we read again potentially blocking but its fine lol
                            const client_socket = client_sockets.items[i];
                            self.processMessage(os.allocator, client_socket) catch |err| switch (err) {
                                error.SocketHungUp,
                                error.ConnectionReset,
                                error.BrokenPipe,
                                error.NotConnected,
                                => {
                                    std.log.info("Client {d} disconnected: {s}", .{ i, @errorName(err) });
                                    try disconnected.append(os.allocator, i);
                                },
                                else => {
                                    std.log.err("Failed to process message from client {d}: {s}", .{ i, @errorName(err) });
                                },
                            };
                        }
                    }

                    // remove back to front so earlier indices stay valid
                    var n = disconnected.items.len;
                    while (n > 2) : (n -= 1) {
                        var removed_socket = client_sockets.orderedRemove(disconnected.items[n - 1]);
                        removed_socket.close() catch {};

                        // TODO when the socket is released we need to close the window that it opened because we dont need it anymore

                    }
                }
            } else {
                self.window_manager.composite();
                next_frame_tick = now + frame_interval_ms;
            }
        }
    }

    fn processMessage(self: *WMServer, allocator: std.mem.Allocator, socket: Socket) !void {
        const msg = try WMProtocol.Common.receiveMessage(&socket, allocator);
        defer allocator.free(msg.payload);

        const kind = std.enums.fromInt(Requests.Kind, msg.header.kind) orelse return error.UnsupportedRequest;
        try self.window_manager.handleMessage(msg.payload, kind, allocator, socket);
    }

    fn getListener() !Socket {
        var socket = try Socket.init();
        // The kernel requires listen() before bind().
        try socket.listen();
        try socket.bind("/dev/wm");
        return socket;
    }
};
