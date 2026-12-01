const std = @import("std");
const Process = @import("../../proc/process.zig");
const Waiter = @import("../../sched/waiter.zig");

pub const IN: u16 = 0x001;
pub const OUT: u16 = 0x004;
pub const ERR: u16 = 0x008;
pub const HUP: u16 = 0x010;
pub const NVAL: u16 = 0x020;

pub const PollFd = extern struct {
    fd: i32,
    events: i16,
    revents: i16,
};

pub const PollTable = struct {
    entries: [Process.max_open_files * 2]Waiter.PollWaiter = undefined,
    len: usize = 0,
    process: *Process.Process,

    pub fn add(self: *PollTable, queue: *Waiter.WaitQueue) void {
        for (self.entries[0..self.len]) |*entry| {
            if (entry.queue == queue) return;
        }
        std.debug.assert(self.len < self.entries.len);
        queue.addPollWaiter(&self.entries[self.len], self.process);
        self.len += 1;
    }

    pub fn clear(self: *PollTable) void {
        while (self.len > 0) {
            self.len -= 1;
            self.entries[self.len].remove();
        }
    }
};
