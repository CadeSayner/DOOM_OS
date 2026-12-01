const std = @import("std");
const Abi = @import("abi.zig");
const Context = @import("../context.zig");
const Process = @import("../proc/process.zig");
const Poll = @import("../fs/vfs/poll.zig");
const InterruptRegisters = @import("../arch/x86/idt.zig").InterruptRegisters;

extern fn irq_save() u32;
extern fn irq_restore(flags: u32) void;

pub fn poll(regs: *InterruptRegisters) i32 {
    const proc = Context.ctx.scheduler.executing_process orelse return -Abi.ESRCH;
    const count = regs.ecx;
    if (count > Process.max_open_files) return -Abi.EINVAL;
    const bytes: []u8 = if (count == 0) &.{} else
        proc.userBuffer(regs.ebx, count * @sizeOf(Poll.PollFd)) orelse return -Abi.EFAULT;
    const timeout: i32 = @bitCast(regs.edx);
    const flags = irq_save();
    defer irq_restore(flags);
    const deadline = if (timeout > 0) Context.ctx.timer.getMillis() + @as(u32, @intCast(timeout)) else 0;
    var table: Poll.PollTable = .{ .process = proc };
    defer table.clear();

    while (true) {
        var ready_count: i32 = 0;
        for (0..count) |i| {
            const raw = bytes[i * @sizeOf(Poll.PollFd) ..][0..@sizeOf(Poll.PollFd)];
            var item: Poll.PollFd = undefined;
            @memcpy(std.mem.asBytes(&item), raw);
            const events: u16 = @bitCast(item.events);
            const ready: u16 = if (item.fd < 0)
                0
            else if (item.fd == 1)
                events & Poll.OUT
            else if (proc.getFile(@intCast(item.fd))) |file|
                file.poll(events, if (timeout == 0) null else &table)
            else
                Poll.NVAL;
            item.revents = @bitCast(ready);
            @memcpy(raw, std.mem.asBytes(&item));
            if (ready != 0) ready_count += 1;
        }
        if (ready_count != 0 or timeout == 0) return ready_count;

        if (timeout > 0) {
            const now = Context.ctx.timer.getMillis();
            if (now >= deadline) return 0;
            Context.ctx.timer.waiters.add(proc, deadline - now) catch return -Abi.ENOMEM;
        }
        proc.status = .Waiting;
        Context.ctx.scheduler.schedule();
        if (timeout > 0) Context.ctx.timer.waiters.cancel(proc);
        table.clear();
    }
}
