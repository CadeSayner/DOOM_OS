const std = @import("std");
const Process = @import("../proc/process.zig").Process;
const Queue = @import("../lib/queue.zig").Queue;
const Context = @import("../context.zig");

const max_waiters = 64;

extern fn irq_save() u32;
extern fn irq_restore(flags: u32) void;

pub const Waiter = struct {
    waiting_process: *Process,
    ticks_remaining: ?u64,

    // The waiter is invalid after this is called and should not be used again
    pub fn wake(self: *Waiter) void {
        if (self.waiting_process.status == .Waiting) {
            self.waiting_process.status = .Ready;
            (Context.ctx.scheduler.addProcess(self.waiting_process) catch |err| switch (err) {
                error.QueueFull => @panic("No more space on the run queue"),
            });
        }
        self.waiting_process.removeWaiterRef();
    }

    pub fn init(proc: *Process, ticks: ?u64) Waiter {
        proc.addWaiterRef();
        return .{ .waiting_process = proc, .ticks_remaining = ticks };
    }
};

pub const TimedWaitList = struct {
    entries: [max_waiters]?Waiter = [_]?Waiter{null} ** max_waiters,
    pub fn add(self: *TimedWaitList, proc: *Process, ticks: u64) !void {
        const flags = irq_save();
        for (&self.entries) |*slot| {
            if (slot.* == null) {
                slot.* = Waiter.init(proc, ticks);
                irq_restore(flags);
                return;
            }
        }
        irq_restore(flags);
        return error.WaitListFull;
    }

    pub fn tick(self: *TimedWaitList) void {
        for (&self.entries) |*slot| {
            if (slot.*) |*waiter| {
                if (waiter.ticks_remaining orelse continue > 0) {
                    waiter.ticks_remaining.? -= 1;
                } else {
                    waiter.wake();
                    slot.* = null; // free the space in the list back up for another waiter, invalidating the wake pointer as is required
                }
            }
        }
    }

    pub fn cancel(self: *TimedWaitList, proc: *Process) void {
        const flags = irq_save();
        defer irq_restore(flags);
        for (&self.entries) |*slot| {
            if (slot.*) |*waiter| {
                if (waiter.waiting_process == proc) {
                    proc.removeWaiterRef();
                    slot.* = null;
                    return;
                }
            }
        }
    }
};

pub const PollWaiter = struct {
    process: *Process,
    queue: *WaitQueue,
    next: ?*PollWaiter,

    pub fn remove(self: *PollWaiter) void {
        var link = &self.queue.poll_waiters;
        while (link.*) |entry| {
            if (entry == self) {
                link.* = entry.next;
                self.process.removeWaiterRef();
                return;
            }
            link = &entry.next;
        }
        unreachable;
    }
};

pub const WaitQueue = struct {
    waiters: Queue(max_waiters, Waiter) = .{},
    poll_waiters: ?*PollWaiter = null,

    // Caller holds interrupts disabled until the registration is removed.
    pub fn addPollWaiter(self: *WaitQueue, waiter: *PollWaiter, process: *Process) void {
        process.addWaiterRef();
        waiter.* = .{ .process = process, .queue = self, .next = self.poll_waiters };
        self.poll_waiters = waiter;
    }

    pub fn addWaiter(self: *WaitQueue, process: *Process) !void {
        const flags = irq_save();
        defer irq_restore(flags);
        const waiter = Waiter.init(process, null);
        self.waiters.enqueue(waiter) catch |err| {
            process.removeWaiterRef();
            return err;
        };
    }

    pub fn wakeAll(self: *WaitQueue) void {
        while (self.waiters.len > 0) {
            self.wakeOne();
        }
        var entry = self.poll_waiters;
        while (entry) |waiter| : (entry = waiter.next) {
            const proc = waiter.process;
            if (proc.status == .Waiting) {
                proc.status = .Ready;
                Context.ctx.scheduler.addProcess(proc) catch @panic("No more space on the run queue");
            }
        }
    }

    pub fn wakeOne(self: *WaitQueue) void {
        var waiter = self.waiters.dequeue() orelse return;
        waiter.wake();
    }

    pub fn wait(self: *WaitQueue) !void {
        const flags = irq_save();
        defer irq_restore(flags);
        const proc = Context.ctx.scheduler.executing_process orelse return error.ProcessNotFound;
        proc.status = .Waiting;
        self.addWaiter(proc) catch |err| {
            proc.status = .Running;
            return err;
        };
        Context.ctx.scheduler.schedule();
    }
};
