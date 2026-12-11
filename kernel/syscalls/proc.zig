const std = @import("std");
const Abi = @import("abi.zig");
const Process = @import("../proc/process.zig");
const Timer = @import("../drivers/timer.zig");
const InterruptRegisters = @import("../arch/x86/idt.zig").InterruptRegisters;
const Context = @import("../context.zig");

extern fn irq_save() u32;
extern fn irq_restore(flags: u32) void;

const max_path_len = 256;

pub fn getpid(_: *InterruptRegisters) i32 {
    const proc = Context.ctx.scheduler.executing_process orelse return -Abi.ESRCH;
    return @bitCast(proc.pid);
}

/// kill(pid: ebx): terminates another user process.
pub fn kill(regs: *InterruptRegisters) i32 {
    const caller = Context.ctx.scheduler.executing_process orelse return -Abi.ESRCH;
    if (regs.ebx == caller.pid) return -Abi.EINVAL;

    const target = Process.findProcess(regs.ebx) orelse return -Abi.ESRCH;
    terminateProcess(target, 128 + 9);
    return 0;
}

/// exit(code: ebx): terminates the calling process, does not return.
pub fn exit(regs: *InterruptRegisters) noreturn {
    const proc = Context.ctx.scheduler.executing_process orelse @panic("Exit syscall triggered with no calling process!");
    const code: i32 = @bitCast(regs.ebx);
    if (code != 0) std.log.err("Process exited with code {d}", .{code});
    terminateProcess(proc, code);
    Context.ctx.scheduler.schedule();
    //schedule here now which will basically go back to the kernel thread which will must loop
    unreachable;
}

/// execve(path: ebx, argv: ecx) -> queues a child process with PTY stdin/stdout.
pub fn execve(regs: *InterruptRegisters) i32 {
    return createChild(regs, false);
}

/// spawn(path: ebx, argv: ecx) -> child PID and tracks it for waitpid.
pub fn spawn(regs: *InterruptRegisters) i32 {
    return createChild(regs, true);
}

fn createChild(regs: *InterruptRegisters, waitable: bool) i32 {
    const proc = Context.ctx.scheduler.executing_process orelse return -Abi.ESRCH;
    var path = proc.userString(regs.ebx, max_path_len) orelse return -Abi.EFAULT;
    while (std.mem.startsWith(u8, path, "./")) path = path[2..];
    while (std.mem.startsWith(u8, path, "/")) path = path[1..];

    const allocator = Context.ctx.allocator;
    var arguments: std.ArrayList([]const u8) = .empty;
    defer arguments.deinit(allocator);

    if (regs.ecx == 0) {
        arguments.append(allocator, path) catch return -Abi.ENOMEM;
    } else {
        var index: u32 = 0;
        var terminated = false;
        while (index < Process.max_process_arguments) : (index += 1) {
            const pointer_offset = index * @sizeOf(u32);
            const pointer_address = std.math.add(u32, regs.ecx, pointer_offset) catch return -Abi.EFAULT;
            const pointer_bytes = proc.userBuffer(pointer_address, @sizeOf(u32)) orelse return -Abi.EFAULT;
            const argument_address = std.mem.readInt(u32, pointer_bytes[0..@sizeOf(u32)], .little);
            if (argument_address == 0) {
                terminated = true;
                break;
            }
            const argument = proc.userString(argument_address, Process.max_process_argument_length) orelse return -Abi.EFAULT;
            arguments.append(allocator, argument) catch return -Abi.ENOMEM;
        }
        if (!terminated) return -Abi.EINVAL;
        if (arguments.items.len == 0) arguments.append(allocator, path) catch return -Abi.ENOMEM;
    }

    const new_proc = Process.elf32_parse_file(path, allocator, arguments.items) catch |err| return Abi.errnoOf(err);
    const stdin_file = Context.ctx.vfs.open("dev/pty", 0, allocator) catch |err| {
        destroyUnscheduledProcess(new_proc);
        return Abi.errnoOf(err);
    };
    const stdout_file = Context.ctx.vfs.open("dev/pty", 0, allocator) catch |err| {
        stdin_file.close(allocator);
        destroyUnscheduledProcess(new_proc);
        return Abi.errnoOf(err);
    };
    new_proc.open_files[0] = stdin_file;
    new_proc.open_files[1] = stdout_file;
    if (waitable) new_proc.parent_pid = proc.pid;

    Context.ctx.scheduler.addProcess(new_proc) catch |err| {
        destroyUnscheduledProcess(new_proc);
        return Abi.errnoOf(err);
    };

    return if (waitable) @bitCast(new_proc.pid) else 0;
}

/// waitpid(pid: ebx) -> child exit status | -errno.
pub fn waitpid(regs: *InterruptRegisters) i32 {
    const caller = Context.ctx.scheduler.executing_process orelse return -Abi.ESRCH;
    const child = Process.findProcessIncludingTerminated(regs.ebx) orelse return -Abi.ESRCH;
    if (child.parent_pid != caller.pid or child.waited) return -Abi.ESRCH;

    const flags = irq_save();
    const stdin = caller.getFile(0);
    if (stdin) |file| file.setInputEcho(false);
    while (child.status != .Terminated) {
        caller.waiting_for_pid = child.pid;
        caller.status = .Waiting;
        Context.ctx.scheduler.schedule();
    }

    caller.waiting_for_pid = null;
    child.waited = true;
    child.parent_pid = null;
    const raw_exit_code: u32 = @bitCast(child.exit_code);
    const exit_code: u32 = @truncate(raw_exit_code);
    Context.ctx.scheduler.addProcessToReapQueue(child) catch {
        child.waited = false;
        child.parent_pid = caller.pid;
        if (stdin) |file| file.setInputEcho(true);
        irq_restore(flags);
        return -Abi.ENOMEM;
    };
    if (stdin) |file| {
        file.discardPendingInput();
        file.setInputEcho(true);
    }
    irq_restore(flags);
    return @intCast(exit_code);
}

fn destroyUnscheduledProcess(proc: *Process.Process) void {
    proc.destroy() catch |err| {
        std.log.err("Failed to clean up process after execve error: {s}", .{@errorName(err)});
    };
}

fn terminateProcess(proc: *Process.Process, exit_code: i32) void {
    proc.exit_code = exit_code;
    proc.status = .Terminated;

    if (proc.parent_pid) |parent_pid| {
        if (Process.findProcess(parent_pid)) |parent| {
            if (parent.waiting_for_pid == proc.pid and parent.status == .Waiting) {
                parent.waiting_for_pid = null;
                parent.status = .Ready;
                Context.ctx.scheduler.addProcess(parent) catch @panic("Failed to wake parent process.");
            }
            return;
        }
    }

    Context.ctx.scheduler.addProcessToReapQueue(proc) catch @panic("Failed to add process to reap queue.");
}

/// get_proc_uptime() -> elapsed 50 ms ticks, as expected by the bundled Doom port.
pub fn getProcUptime(regs: *InterruptRegisters) i32 {
    _ = regs;
    const proc = Context.ctx.scheduler.executing_process orelse return -Abi.ESRCH;
    return @bitCast(@as(u32, @truncate(Context.ctx.timer.getMillis() -% proc.start_time_ms)));
}

/// get_system_uptime() -> elapsed seconds since the timer started.
pub fn getSystemUptime(_: *InterruptRegisters) i32 {
    const uptime_seconds: u32 = @truncate(Context.ctx.timer.getMillis() / 1000);
    return @bitCast(uptime_seconds);
}

/// sleep(ms: ebx): waits with interrupts enabled so the timer keeps ticking.
pub fn sleep(regs: *InterruptRegisters) i32 {
    const ms: u64 = regs.ebx;
    const flags = irq_save();

    const proc = Context.ctx.scheduler.executing_process orelse {
        irq_restore(flags);
        return -Abi.ESRCH;
    };
    proc.status = .Waiting;
    Context.ctx.timer.waiters.add(proc, ms) catch return -Abi.ENOMEM;
    Context.ctx.scheduler.schedule();

    irq_restore(flags);
    return 0;
}
