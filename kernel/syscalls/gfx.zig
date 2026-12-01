const Abi = @import("abi.zig");
const InterruptRegisters = @import("../arch/x86/idt.zig").InterruptRegisters;
const Context = @import("../context.zig");
const Vga = @import("../drivers/vga.zig");
const std = @import("std");

const FramebufferInfo = extern struct {
    width: u32,
    height: u32,
    pitch_bytes: u32,
    bits_per_pixel: u8,
    framebuffer_type: u8,
    red_position: u8,
    red_mask_size: u8,
    green_position: u8,
    green_mask_size: u8,
    blue_position: u8,
    blue_mask_size: u8,
};

/// map_fb() -> virtual address of the linear framebuffer in the caller's address space.
pub fn mapFramebuffer(regs: *InterruptRegisters) i32 {
    _ = regs;
    const proc = Context.ctx.scheduler.executing_process orelse return -Abi.ESRCH;
    const address = proc.page_directory.mapLinearFrameBuffer(Context.ctx.allocator) catch |err| return Abi.errnoOf(err);
    return @bitCast(address);
}

/// framebuffer_info(out: ebx) -> 0 or -errno.
pub fn framebufferInfo(regs: *InterruptRegisters) i32 {
    const proc = Context.ctx.scheduler.executing_process orelse return -Abi.ESRCH;
    const buffer = proc.userBuffer(regs.ebx, @sizeOf(FramebufferInfo)) orelse return -Abi.EFAULT;
    const fb = Vga.getLinearFrameBuffer();
    if (!fb.available) return -Abi.ENODEV;
    const info: FramebufferInfo = .{
        .width = fb.fb_width,
        .height = fb.fb_height,
        .pitch_bytes = fb.pitch_pixels,
        .bits_per_pixel = fb.bpp,
        .framebuffer_type = fb.framebuffer_type,
        .red_position = fb.red_position,
        .red_mask_size = fb.red_mask_size,
        .green_position = fb.green_position,
        .green_mask_size = fb.green_mask_size,
        .blue_position = fb.blue_position,
        .blue_mask_size = fb.blue_mask_size,
    };
    @memcpy(buffer, std.mem.asBytes(&info));
    return 0;
}
