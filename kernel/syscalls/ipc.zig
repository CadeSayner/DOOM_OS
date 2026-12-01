const std = @import("std");
const Abi = @import("abi.zig");
const Process = @import("../proc/process.zig").Process;
const Context = @import("../context.zig");
const File = @import("../fs/vfs/vfs.zig").File;
const Socket = @import("../ipc/socket/socket.zig").Socket;
const InterruptRegisters = @import("../arch/x86/idt.zig").InterruptRegisters;

fn currentProcess() !*Process {
    return Context.ctx.scheduler.executing_process orelse return error.ProcessNotFound;
}

fn resolveSocket(proc: *Process, fd: u32) !*Socket {
    const file = proc.getFile(fd) orelse return error.BadFileDescriptor;
    return switch (file.implementation) {
        .socket => |s| s,
        else => error.NotASocket,
    };
}

fn copyUserAddr(proc: *Process, addr_ptr: usize, addr_len: usize) ![]const u8 {
    if (addr_ptr == 0 or addr_len == 0) return error.BadBufferAddress;
    return proc.userBuffer(addr_ptr, addr_len) orelse return error.BadBufferAddress;
}

fn attachSocketFile(proc: *Process, allocator: std.mem.Allocator, sock: *Socket) i32 {
    const file_obj = allocator.create(File) catch {
        sock.close(allocator);
        return -Abi.ENOMEM;
    };
    file_obj.* = .{
        .implementation = .{
            .socket = sock,
        },
    };

    const fd = proc.addFile(file_obj) orelse {
        file_obj.close(allocator) catch {};
        return -Abi.EMFILE;
    };

    return @intCast(fd);
}

// socket()
pub fn socket(regs: *InterruptRegisters) i32 {
    _ = regs;

    const proc = currentProcess() catch |err| return Abi.errnoOf(err);
    const allocator = Context.ctx.allocator;

    const socket_file_obj = Socket.getDescriptor(allocator) catch |err| return Abi.errnoOf(err);
    const fd = proc.addFile(socket_file_obj) orelse {
        socket_file_obj.close(allocator) catch {};
        return -Abi.EMFILE;
    };
    return @intCast(fd);
}

// bind(fd, addr_ptr, addr_len)
pub fn bind(regs: *InterruptRegisters) i32 {
    const proc = currentProcess() catch |err| return Abi.errnoOf(err);
    const allocator = Context.ctx.allocator;

    const sock = resolveSocket(proc, regs.ebx) catch |err| return Abi.errnoOf(err);
    const addr = copyUserAddr(proc, regs.ecx, regs.edx) catch |err| return Abi.errnoOf(err);

    sock.bind(addr, allocator) catch |err| return Abi.errnoOf(err);
    return 0;
}

// listen(fd)
pub fn listen(regs: *InterruptRegisters) i32 {
    const proc = currentProcess() catch |err| return Abi.errnoOf(err);
    const sock = resolveSocket(proc, regs.ebx) catch |err| return Abi.errnoOf(err);

    sock.listen() catch |err| return Abi.errnoOf(err);
    return 0;
}

// accept(fd)
pub fn accept(regs: *InterruptRegisters) i32 {
    const proc = currentProcess() catch |err| return Abi.errnoOf(err);
    const allocator = Context.ctx.allocator;

    const listener_sock = resolveSocket(proc, regs.ebx) catch |err| return Abi.errnoOf(err);
    const pending_socket = listener_sock.accept() catch |err| return Abi.errnoOf(err);

    return attachSocketFile(proc, allocator, pending_socket);
}

// connect(fd, addr_ptr, addr_len)
pub fn connect(regs: *InterruptRegisters) i32 {
    const proc = currentProcess() catch |err| return Abi.errnoOf(err);
    const allocator = Context.ctx.allocator;

    const sock = resolveSocket(proc, regs.ebx) catch |err| return Abi.errnoOf(err);
    const addr = copyUserAddr(proc, regs.ecx, regs.edx) catch |err| return Abi.errnoOf(err);

    sock.connect(addr, allocator) catch |err| return Abi.errnoOf(err);
    return 0;
}
