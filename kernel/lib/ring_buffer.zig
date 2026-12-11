const WaitQueue = @import("../sched/waiter.zig").WaitQueue;
extern fn irq_save() u32;
extern fn irq_restore(flags: u32) void;

pub fn RingBuffer(comptime T: type, comptime capacity: usize) type {
    return struct {
        const Self = @This();

        buf: [capacity]T = undefined,
        read_idx: usize = 0,
        write_idx: usize = 0,
        len: usize = 0,

        pub fn isEmpty(self: *const Self) bool {
            return self.len == 0;
        }

        pub fn isFull(self: *const Self) bool {
            return self.len == capacity;
        }

        pub fn push(self: *Self, item: T) bool {
            if (self.isFull()) return false;
            self.buf[self.write_idx] = item;
            self.write_idx = (self.write_idx + 1) % capacity;
            self.len += 1;
            return true;
        }

        pub fn freeSpace(self: *Self) usize {
            return capacity - self.len;
        }

        pub fn pop(self: *Self) ?T {
            if (self.isEmpty()) return null;
            const item = self.buf[self.read_idx];
            self.read_idx = (self.read_idx + 1) % capacity;
            self.len -= 1;
            return item;
        }
    };
}

pub fn LineDisciplineRingBuffer(comptime capacity: usize) type {
    return struct {
        const Self = @This();
        discipline_buffer: [capacity]u8 = undefined,
        line_len: usize = 0,
        ring_buffer: RingBuffer(u8, capacity) = .{},
        read_queue: WaitQueue = .{},
        write_queue: WaitQueue = .{},

        pub fn push(self: *Self, item: u8) !void {
            if (item == '\n') {
                const space_needed = self.line_len + 1;
                while (self.ring_buffer.freeSpace() < space_needed) {
                    try self.write_queue.wait();
                }
                for (self.discipline_buffer[0..self.line_len]) |c| {
                    if (!self.ring_buffer.push(c)) return error.NoFreeSpace;
                }
                if (!self.ring_buffer.push(item)) return error.NoFreeSpace;
                self.read_queue.wakeAll();
                self.line_len = 0;
            } else {
                if (self.line_len >= capacity - 1) return error.NoFreeSpace;
                self.discipline_buffer[self.line_len] = item;
                self.line_len += 1;
            }
        }

        pub fn pushRaw(self: *Self, item: u8) !void {
            while (!self.ring_buffer.push(item)) {
                try self.write_queue.wait();
            }
            self.read_queue.wakeAll();
        }

        pub fn discardPendingInput(self: *Self) void {
            const flags = irq_save();
            defer irq_restore(flags);
            self.line_len = 0;
            self.ring_buffer.read_idx = self.ring_buffer.write_idx;
            self.ring_buffer.len = 0;
            self.write_queue.wakeAll();
        }

        pub fn tryPop(self: *Self) ?u8 {
            const flags = irq_save();
            defer irq_restore(flags);
            const item = self.ring_buffer.pop();
            self.write_queue.wakeAll();
            return item;
        }

        pub fn pop(self: *Self) !?u8 {
            const flags = irq_save();
            defer irq_restore(flags);
            while (true) {
                if (self.ring_buffer.pop()) |byte| {
                    self.write_queue.wakeAll();
                    return byte;
                }
                try self.read_queue.wait();
            }
        }
    };
}

pub fn WaitableRingBuffer(comptime T: type, comptime capacity: usize) type {
    return struct {
        const Self = @This();

        ring_buffer: RingBuffer(T, capacity) = .{},
        read_queue: WaitQueue = .{},
        write_queue: WaitQueue = .{},
        reader_closed: bool = false,
        writer_closed: bool = false,

        pub fn pop(self: *Self) !?T {
            const flags = irq_save();
            defer irq_restore(flags);
            while (true) {
                if (self.ring_buffer.pop()) |item| {
                    self.write_queue.wakeAll();
                    return item;
                }
                if (self.writer_closed) return null;
                try self.read_queue.wait();
            }
        }

        pub fn push(self: *Self, item: T) !void {
            const flags = irq_save();
            defer irq_restore(flags);
            while (true) {
                if (self.reader_closed) return error.BrokenPipe;
                if (self.ring_buffer.push(item)) {
                    self.read_queue.wakeAll();
                    return;
                }
                try self.write_queue.wait();
            }
        }

        pub fn tryPop(self: *Self) ?T {
            const flags = irq_save();
            defer irq_restore(flags);
            const item = self.ring_buffer.pop();
            self.write_queue.wakeAll();
            return item;
        }

        pub fn closeReader(self: *Self) void {
            const flags = irq_save();
            defer irq_restore(flags);
            self.reader_closed = true;
            self.write_queue.wakeAll();
        }

        pub fn closeWriter(self: *Self) void {
            const flags = irq_save();
            defer irq_restore(flags);
            self.writer_closed = true;
            self.read_queue.wakeAll();
        }
    };
}
