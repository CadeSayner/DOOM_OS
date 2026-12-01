const Abi = @import("abi.zig");
const Context = @import("../context.zig");
const InterruptRegisters = @import("../arch/x86/idt.zig").InterruptRegisters;
const Process = @import("../proc/process.zig");
const Constants = @import("../lib/constants.zig");
const std = @import("std");

fn invalidatePage(page: u32) void {
    const addr = page * Constants.frame_size;
    asm volatile ("invlpg (%[addr])"
        :
        : [addr] "r" (addr),
        : .{ .memory = true });
}

/// brk(addr: ebx) -> current break when addr is 0, 1 on success, -ENOMEM on failure.
/// The heap pages are mapped lazily by the page fault handler.
pub fn brk(regs: *InterruptRegisters) i32 {
    const proc = Context.ctx.scheduler.executing_process orelse return -Abi.ESRCH;
    if (regs.ebx == 0) return @bitCast(proc.brk);
    return if (proc.setBrk(regs.ebx)) 1 else -Abi.ENOMEM;
}

/// map_buffer(addr: ebx, len: ecx, target_pid: edx) -> target address or -errno.
pub fn mapBuffer(regs: *InterruptRegisters) i32 {
    const source = Context.ctx.scheduler.executing_process orelse return -Abi.ESRCH;
    const target = Process.findProcess(regs.edx) orelse return -Abi.ESRCH;
    const addr = regs.ebx;
    const len = regs.ecx;
    if (len == 0) return -Abi.EINVAL;
    const end = std.math.add(u32, addr, len) catch return -Abi.EFAULT;
    if (!source.isUserRangeValid(addr, len)) return -Abi.EFAULT;

    const first_page = addr / Constants.frame_size;
    const last_page = (end - 1) / Constants.frame_size;
    const page_count = last_page - first_page + 1;
    const region_start = Process.shared_buffer_start / Constants.frame_size;
    const region_end = Process.shared_buffer_end / Constants.frame_size;
    if (page_count > region_end - region_start) return -Abi.ENOMEM;

    var target_page: u32 = region_start;
    var free_pages: u32 = 0;
    var page: u32 = region_start;
    while (page < region_end) : (page += 1) {
        if (target.page_directory.lookup(page) != null) {
            free_pages = 0;
            target_page = page + 1;
        } else {
            free_pages += 1;
            if (free_pages == page_count) break;
        }
    }
    if (free_pages != page_count) return -Abi.ENOMEM;

    // Materialize untouched lazy heap pages and verify every source page before sharing.
    page = first_page;
    while (page <= last_page) : (page += 1) {
        if (source.page_directory.lookup(page) == null) {
            const page_start = page * Constants.frame_size;
            if (page_start + Constants.frame_size <= source.sbrk or page_start >= source.brk) return -Abi.EFAULT;
            const frame = Context.ctx.frame_allocator.allocateFrame();
            const bytes: [*]u8 = @ptrFromInt(frame);
            @memset(bytes[0..Constants.frame_size], 0);
            source.page_directory.addMapping(page, Constants.virtToPhys(frame) / Constants.frame_size, Context.ctx.allocator) catch {
                Context.ctx.frame_allocator.freeVaddrFrame(frame);
                return -Abi.ENOMEM;
            };
            invalidatePage(page);
        }
        const frame = source.page_directory.lookupWritableUser(page) orelse return -Abi.EFAULT;
        if (frame >= Constants.max_physical_frames) return -Abi.EFAULT;
    }

    var mapped: u32 = 0;
    while (mapped < page_count) : (mapped += 1) {
        const frame = source.page_directory.lookupWritableUser(first_page + mapped).?;
        target.page_directory.addMapping(target_page + mapped, frame, Context.ctx.allocator) catch {
            for (0..mapped) |i| {
                const mapped_page = target_page + @as(u32, @intCast(i));
                target.page_directory.removeMapping(mapped_page);
                if (target == source) invalidatePage(mapped_page);
            }
            return -Abi.ENOMEM;
        };
        if (target == source) invalidatePage(target_page + mapped);
    }
    return @bitCast(target_page * Constants.frame_size + addr % Constants.frame_size);
}
