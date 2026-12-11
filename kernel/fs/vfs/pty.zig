const LineDisciplineRingBuffer = @import("../../lib/ring_buffer.zig").LineDisciplineRingBuffer(4096);
const std = @import("std");
const OpenFlags = @import("../../syscalls/io.zig").OpenFlags;
const Poll = @import("../../fs/vfs/poll.zig");

// this is the actual device which the inode has a reference to when the inode is freed it must free its devices as well
pub const Pty = struct {
    input_buffer: *LineDisciplineRingBuffer,
    output_buffer: *LineDisciplineRingBuffer,
    reference_count: u32 = 0,
    echo_enabled: bool = true,

    pub fn init(allocator: std.mem.Allocator) !Pty {
        const input_buff = try allocator.create(LineDisciplineRingBuffer);
        errdefer allocator.destroy(input_buff);
        input_buff.* = .{};

        const output_buff = try allocator.create(LineDisciplineRingBuffer);
        errdefer allocator.destroy(output_buff);
        output_buff.* = .{};

        return .{ .input_buffer = input_buff, .output_buffer = output_buff };
    }

    pub fn addRef(self: *Pty) void {
        self.reference_count += 1;
    }

    pub fn removeRef(self: *Pty) u32 {
        if (self.reference_count == 0) return 0;
        self.reference_count -= 1;
        return self.reference_count;
    }

    pub fn deinit(self: *Pty, allocator: std.mem.Allocator) void {
        allocator.destroy(self.input_buffer);
        allocator.destroy(self.output_buffer);
    }
};

pub const PtyRole = enum {
    master,
    slave,
};

// this is the descriptor which holds a reference to the underlying Pty which is registered in the filesystem in the inode
// shares ownership of the Pty, thus allocator needs to be the same instance with which the pty was created with
pub const PtyFile = struct {
    pty: *Pty,
    role: PtyRole,

    pub fn init(pty: *Pty, role: PtyRole) PtyFile {
        pty.addRef();
        return .{
            .pty = pty,
            .role = role,
        };
    }

    pub fn read(self: *PtyFile, buffer: []u8) !usize {
        const source = switch (self.role) {
            .slave => self.pty.input_buffer,
            .master => self.pty.output_buffer,
        };
        var count: u32 = 0;
        while (count < buffer.len) {
            if (count == 0) {
                buffer[0] = (try source.pop()) orelse return 0;
                count = 1;
            } else {
                if (source.tryPop()) |byte| {
                    buffer[count] = byte;
                    count += 1;
                } else {
                    break;
                }
            }
        }
        return count;
    }

    pub fn poll(self: *PtyFile, events: u16, table: ?*Poll.PollTable) u16 {
        // just do the read and write logic one after the other
        const source = switch (self.role) {
            .slave => self.pty.input_buffer,
            .master => self.pty.output_buffer,
        };

        const dest = switch (self.role) {
            .slave => self.pty.output_buffer,
            .master => self.pty.input_buffer,
        };

        if (table) |t| {
            t.add(&source.read_queue);
            if (events & Poll.OUT != 0) t.add(&dest.write_queue);
        }

        var ready: u16 = 0;
        if (events & Poll.IN != 0 and (!source.ring_buffer.isEmpty())) ready |= Poll.IN;
        if (events & Poll.OUT != 0 and !dest.ring_buffer.isFull()) ready |= Poll.OUT;

        return ready;
    }

    pub fn write(self: *PtyFile, buffer: []const u8) !usize {
        var count: usize = 0;
        while (count < buffer.len) {
            switch (self.role) {
                .master => {
                    self.pty.input_buffer.push(buffer[count]) catch |err| return if (count != 0) count else err;
                    count += 1;
                    if (self.pty.echo_enabled) self.pty.output_buffer.pushRaw(buffer[count - 1]) catch return count;
                },
                .slave => {
                    self.pty.output_buffer.pushRaw(buffer[count]) catch |err| return if (count != 0) count else err;
                    count += 1;
                },
            }
        }
        return count;
    }

    pub fn discardPendingInput(self: *PtyFile) void {
        if (self.role == .slave) self.pty.input_buffer.discardPendingInput();
    }

    pub fn setInputEcho(self: *PtyFile, enabled: bool) void {
        if (self.role == .slave) self.pty.echo_enabled = enabled;
    }

    pub fn deinit(self: PtyFile, allocator: std.mem.Allocator) void {
        if (self.pty.removeRef() == 0) {
            self.pty.deinit(allocator);
            allocator.destroy(self.pty);
        }
    }
};
