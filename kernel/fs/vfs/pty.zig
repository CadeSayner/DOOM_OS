const WaitableRingBuffer = @import("../../lib/ring_buffer.zig").WaitableRingBuffer;
const std = @import("std");
const OpenFlags = @import("../../syscalls/io.zig").OpenFlags;

// this is the actual device which the inode has a reference to when the inode is freed it must free its devices as well
pub const Pty = struct {
    input_buffer: *WaitableRingBuffer(u8, 4096),
    output_buffer: *WaitableRingBuffer(u8, 4096),
    reference_count: u32 = 0,

    pub fn init(allocator: std.mem.Allocator) !Pty {
        const input_buff = try allocator.create(WaitableRingBuffer);
        errdefer allocator.destroy(input_buff);

        const output_buff = try allocator.create(WaitableRingBuffer);
        errdefer allocator.destroy(output_buff);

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
        var count = 0;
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

    pub fn write(self: *PtyFile, buffer: []const u8) void {
        const dest = switch (self.role) {
            .slave => self.pty.output_buffer,
            .master => self.pty.input_buffer,
        };

        var echoing = false;
        var echoing_buffer: *WaitableRingBuffer = undefined;
        if (self.role == PtyRole.master) {
            echoing = true;
            echoing_buffer = self.pty.output_buffer;
        }

        var count = 0;
        while (count < buffer.len) {
            if (count == 0) {
                dest.push(buffer[0]) catch |err| {
                    if (count != 0) return count;
                    return err;
                };
                if (echoing) {
                    echoing_buffer.push(buffer[0]);
                }
                count += 1;
            }
        }
        return count;
    }

    pub fn deinit(self: PtyFile, allocator: std.mem.Allocator) void {
        if (self.pty.removeRef() == 0) {
            allocator.destroy(self.pty);
        }
    }
};
