const WaitQueue = @import("../sched/waiter.zig").WaitQueue;

extern fn irq_save() u32;
extern fn irq_restore(flags: u32) void;

pub fn Queue(comptime capacity: usize, T: type) type {
    return struct {
        const Self = @This();
        buf: [capacity]?T = .{null} ** capacity,
        head: usize = 0,
        tail: usize = 0,
        len: usize = 0,

        pub fn enqueue(self: *Self, object: T) !void {
            if (self.len == capacity) return error.QueueFull;
            self.buf[self.tail] = object;
            self.tail = (self.tail + 1) % capacity;
            self.len += 1;
        }

        pub fn dequeue(self: *Self) ?T {
            if (self.len == 0) return null;
            const object: ?T = self.buf[self.head];
            self.head = (self.head + 1) % capacity;
            self.len -= 1;
            return object;
        }
    };
}

pub fn WaitableQueue(comptime capacity: usize, T: type) type {
    return struct {
        const Self = @This();
        queue: Queue(capacity, T) = .{},
        wait_queue: WaitQueue = .{},
        closed: bool = false,

        pub fn enqueue(self: *Self, object: T) !void {
            const flags = irq_save();
            defer irq_restore(flags);
            if (self.closed) return error.ConnectionClosed;
            try self.queue.enqueue(object);
            self.wait_queue.wakeAll();
        }

        pub fn dequeue(self: *Self) !T {
            const flags = irq_save();
            defer irq_restore(flags);
            while (true) {
                if (self.queue.dequeue()) |value| return value;
                if (self.closed) return error.ConnectionClosed;
                try self.wait_queue.wait();
            }
        }

        pub fn close(self: *Self) void {
            const flags = irq_save();
            defer irq_restore(flags);
            self.closed = true;
            self.wait_queue.wakeAll();
        }
    };
}
