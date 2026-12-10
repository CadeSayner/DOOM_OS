const std = @import("std");
const File = @import("../../fs/vfs/vfs.zig").File;
const WaitableRingBuffer = @import("../../lib/ring_buffer.zig").WaitableRingBuffer;
const WaitableQueue = @import("../../lib/queue.zig").WaitableQueue;
const Poll = @import("../../fs/vfs/poll.zig");

extern fn irq_save() u32;
extern fn irq_restore(flags: u32) void;

pub const SocketRole = enum {
    server,
    client,
    listener,
};

pub const SocketState = enum {
    unconnected,
    listening,
    connected,
    closed,
};

pub const SharedChannel = struct {
    c2s: WaitableRingBuffer(u8, 4096) = .{},
    s2c: WaitableRingBuffer(u8, 4096) = .{},
    ref_count: usize = 2,

    pub fn removeRef(self: *SharedChannel, allocator: std.mem.Allocator) void {
        std.debug.assert(self.ref_count > 0);
        self.ref_count -= 1;
        if (self.ref_count == 0) {
            allocator.destroy(self);
        }
    }
};

var listeners_map: std.StringHashMapUnmanaged(*Socket) = .{};

pub const Socket = struct {
    socket_role: SocketRole = SocketRole.client,
    socket_state: SocketState = SocketState.unconnected,
    shared_channel: ?*SharedChannel = null,
    pending_connection_queue: WaitableQueue(4096, *Socket) = .{},
    bound_address: ?[]const u8 = null,

    pub fn listen(self: *Socket) !void {
        if (self.socket_state == .listening) return;
        if (self.socket_state != .unconnected) return error.InvalidSocketState;
        self.socket_role = .listener;
        self.socket_state = .listening;
    }

    pub fn bind(self: *Socket, addr: []const u8, allocator: std.mem.Allocator) !void {
        const flags = irq_save();
        defer irq_restore(flags);
        if (self.socket_state != .listening) return error.NotListening;
        if (self.bound_address != null) return error.InvalidSocketState;
        if (listeners_map.contains(addr)) return error.AddressInUse;
        const owned_addr = try allocator.dupe(u8, addr);
        errdefer allocator.free(owned_addr);
        try listeners_map.put(allocator, owned_addr, self);
        self.bound_address = owned_addr;
    }

    // returns a socket object that has been picked up from the pending connection queue
    // we wire it into the servers file table at the callsite
    pub fn accept(self: *Socket) !*Socket {
        if (self.socket_state != .listening) return error.NotListening;
        return self.pending_connection_queue.dequeue();
    }

    pub fn connect(self: *Socket, addr: []const u8, allocator: std.mem.Allocator) !void {
        const flags = irq_save();
        defer irq_restore(flags);
        if (self.socket_state != .unconnected) return error.InvalidSocketState;
        const listener_socket = listeners_map.get(addr) orelse return error.ConnectionRefused;

        const shared_channel = try allocator.create(SharedChannel);
        errdefer allocator.destroy(shared_channel);
        shared_channel.* = .{};

        const server_socket = try allocator.create(Socket);
        errdefer allocator.destroy(server_socket);
        server_socket.* = .{
            .socket_role = .server,
            .socket_state = .connected,
            .shared_channel = shared_channel,
        };
        try listener_socket.pending_connection_queue.enqueue(server_socket);

        self.socket_role = .client;
        self.shared_channel = shared_channel;
        self.socket_state = .connected;
    }

    pub fn poll(self: *Socket, events: u16, table: ?*Poll.PollTable) u16 {
        if (self.socket_state == .listening) {
            if (table) |t| {
                if (events & Poll.IN != 0) t.add(&self.pending_connection_queue.wait_queue);
            }
            return if (events & Poll.IN != 0 and self.pending_connection_queue.queue.len != 0) Poll.IN else 0;
        }
        if (self.socket_state != .connected) return Poll.ERR;
        const channel = self.shared_channel orelse return Poll.ERR;
        const incoming = if (self.socket_role == .server) &channel.c2s else &channel.s2c;
        const outgoing = if (self.socket_role == .server) &channel.s2c else &channel.c2s;
        if (table) |t| {
            t.add(&incoming.read_queue);
            if (events & Poll.OUT != 0) t.add(&outgoing.write_queue);
        }
        var ready: u16 = 0;
        if (incoming.writer_closed) ready |= Poll.HUP;
        if (events & Poll.IN != 0 and (!incoming.ring_buffer.isEmpty() or incoming.writer_closed)) ready |= Poll.IN;
        if (events & Poll.OUT != 0 and !outgoing.reader_closed and !outgoing.ring_buffer.isFull()) ready |= Poll.OUT;
        return ready;
    }

    pub fn read(self: *Socket, buffer: []u8) !usize {
        // else we block on the shared channel wait queue on the ringbuffer maybe
        if (buffer.len == 0) return 0;
        if (self.socket_state != .connected) return error.ConnectionClosed;
        const channel = self.shared_channel orelse return error.ConnectionClosed;
        const incoming = switch (self.socket_role) {
            .server => &channel.c2s,
            .client => &channel.s2c,
            .listener => return error.InvalidSocketState,
        };

        var count: usize = 0;
        while (count < buffer.len) {
            if (count == 0) {
                // Block until at least one byte arrives
                buffer[0] = (try incoming.pop()) orelse return 0;
                count = 1;
            } else {
                // Drain any remaining buffered bytes without blocking further
                if (incoming.tryPop()) |byte| {
                    buffer[count] = byte;
                    count += 1;
                } else {
                    break;
                }
            }
        }
        return count;
    }

    pub fn write(self: *Socket, buffer: []const u8) !usize {
        // we just write depending on our role
        if (buffer.len == 0) return 0;
        if (self.socket_state != .connected) return error.ConnectionClosed;
        const channel = self.shared_channel orelse return error.ConnectionClosed;
        const outgoing = switch (self.socket_role) {
            .server => &channel.s2c,
            .client => &channel.c2s,
            .listener => return error.InvalidSocketState,
        };

        var written: usize = 0;
        while (written < buffer.len) {
            outgoing.push(buffer[written]) catch |err| {
                if (written != 0) return written;
                return err;
            };
            written += 1;
        }

        return written;
    }

    pub fn getDescriptor(allocator: std.mem.Allocator) !*File {
        const file = try allocator.create(File);
        errdefer allocator.destroy(file);
        const socket = try allocator.create(Socket);
        socket.* = .{};
        file.* = .{
            .implementation = .{
                .socket = socket,
            },
        };
        return file;
    }

    pub fn close(self: *Socket, allocator: std.mem.Allocator) void {
        const flags = irq_save();
        defer irq_restore(flags);
        if (self.bound_address) |addr| {
            _ = listeners_map.remove(addr);
            allocator.free(addr);
        }
        if (self.socket_role == .listener) {
            self.pending_connection_queue.close();
            while (self.pending_connection_queue.queue.dequeue()) |pending| {
                pending.close(allocator);
            }
        }
        if (self.shared_channel) |channel| {
            switch (self.socket_role) {
                .client => {
                    channel.c2s.closeWriter();
                    channel.s2c.closeReader();
                },
                .server => {
                    channel.s2c.closeWriter();
                    channel.c2s.closeReader();
                },
                .listener => unreachable,
            }
            channel.removeRef(allocator);
        }

        // this is so terrible, please fix it so that we dont assume the creator of this struct allocated on the heap
        allocator.destroy(self);
    }
};
