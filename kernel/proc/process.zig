const std = @import("std");
const File = @import("../fs/vfs/vfs.zig").File;
const Constants = @import("../lib/constants.zig");
const FrameAllocator = @import("../mm/frame_allocator.zig").FrameAllocator;
const Timer = @import("../drivers/timer.zig");
const OpenFlags = @import("../syscalls/io.zig").OpenFlags;

const Vga = @import("../drivers/vga.zig");
const Vfs = @import("../fs/vfs/vfs.zig").Vfs;
const Elf = @import("../lib/elf.zig");
const Context = @import("../context.zig");
const Waiter = @import("../sched/waiter.zig").Waiter;

pub const Status = enum {
    Ready,
    Running,
    Waiting,
    Terminated,
};

pub const max_open_files = 32;
const first_free_fd = 2; // 0 and 1 are the process's ttys
const process_start_virtual_address = 0x08048000;
const page_directory_entry_flags = 0b10000011;
const page_table_flags = 0b00000111; // Present, Read/Write, User
const linear_frame_buffer_virtual_address = 0xA0000000;
pub const shared_buffer_start = 0x90000000;
pub const shared_buffer_end = linear_frame_buffer_virtual_address;
const user_space_end = Constants.kernel_offset;
const stack_base_virtual_address = 0xB0000000;
const stack_pages_above_base = 5;
const stack_pages_below_base = 59; // the initial user esp sits just above the base
const initial_user_stack_pointer = stack_base_virtual_address + 8092;
pub const max_process_arguments = 128;
pub const max_process_argument_length = 256;
const frames_per_kernel_stack = 2;

// chore: come and make Constants.frame_size a global constant for page_size it is used everywhere
const kernel_stack_size = Constants.frame_size * frames_per_kernel_stack;

extern fn switch_to_user_mode_process(e_entry: u32, user_esp: u32) callconv(.c) void;
extern fn load_page_table(page_dir_phys: u32) void;
extern fn switch_context(old_esp: *u32, new_esp: u32) callconv(.c) void;
extern fn irq_save() u32;
extern fn irq_restore(flags: u32) void;
extern var initial_page_dir: [1024]u32;
extern var stack_top: [*]u32;
extern var stack_bottom: [*]u32;

const PageTable = [1024]u32;

pub const PageDirectory = struct {
    page_directory_table: [1024]u32,
    pub fn init(self: *PageDirectory) *PageDirectory {
        self.page_directory_table = [_]u32{0} ** 1024;
        self.mapKernel();
        return self;
    }

    fn mapKernel(self: *PageDirectory) void {
        for (0..255) |i| {
            self.page_directory_table[768 + i] = (i << 22) | page_directory_entry_flags; // Present, Read/Write, User
        }
    }

    pub fn addMapping(self: *PageDirectory, page_number: u32, frame_number: u32, allocator: std.mem.Allocator) !void {
        const pde_index: usize = @intCast((page_number >> 10) & 0x3FF);
        const pte_index: usize = @intCast(page_number & 0x3FF);

        if (self.page_directory_table[pde_index] == 0) {
            const pt_slice = try allocator.alignedAlloc(u32, .fromByteUnits(Constants.frame_size), 1024);
            @memset(pt_slice, 0);

            const pt_virt: usize = @intFromPtr(pt_slice.ptr);
            const pt_phys: u32 = @intCast(Constants.virtToPhys(pt_virt));
            self.page_directory_table[pde_index] = (pt_phys & ~@as(u32, 0xFFF)) | page_table_flags;
        }

        const pde: u32 = self.page_directory_table[pde_index];
        const pt_phys_addr: u32 = pde & ~@as(u32, 0xFFF);
        const pt_virt_addr: usize = @intCast(pt_phys_addr + 0xC0000000);
        const page_table: [*]volatile u32 = @ptrFromInt(pt_virt_addr);

        page_table[pte_index] = ((frame_number << 12) & ~@as(u32, 0xFFF)) | page_table_flags;
    }

    /// Returns the frame number a page is mapped to, if any.
    pub fn lookup(self: *const PageDirectory, page_number: u32) ?u32 {
        const pde = self.page_directory_table[(page_number >> 10) & 0x3FF];
        if (pde & 1 == 0 or pde & 0x80 != 0) return null;
        const page_table: [*]const volatile u32 = @ptrFromInt((pde & ~@as(u32, 0xFFF)) + Constants.kernel_offset);
        const pte = page_table[page_number & 0x3FF];
        if (pte & 1 == 0) return null;
        return pte >> 12;
    }

    pub fn lookupWritableUser(self: *const PageDirectory, page_number: u32) ?u32 {
        const pde = self.page_directory_table[(page_number >> 10) & 0x3FF];
        if (pde & 7 != 7 or pde & 0x80 != 0) return null;
        const page_table: [*]const volatile u32 = @ptrFromInt((pde & ~@as(u32, 0xFFF)) + Constants.kernel_offset);
        const pte = page_table[page_number & 0x3FF];
        if (pte & 7 != 7) return null;
        return pte >> 12;
    }

    pub fn removeMapping(self: *PageDirectory, page_number: u32) void {
        const pde = self.page_directory_table[(page_number >> 10) & 0x3FF];
        if (pde & 1 == 0 or pde & 0x80 != 0) return;
        const page_table: [*]volatile u32 = @ptrFromInt((pde & ~@as(u32, 0xFFF)) + Constants.kernel_offset);
        page_table[page_number & 0x3FF] = 0;
    }

    pub fn mapLinearFrameBuffer(self: *PageDirectory, allocator: std.mem.Allocator) !u32 {
        const fb = Vga.getLinearFrameBuffer();
        if (!fb.available or fb.fb_linear_address == 0 or fb.fb_linear_address > std.math.maxInt(u32) or
            fb.pitch_pixels == 0 or fb.fb_height == 0) return error.InvalidFramebuffer;
        const size = @as(u64, fb.pitch_pixels) * fb.fb_height;
        const offset: u32 = @intCast(fb.fb_linear_address & 0xFFF);
        const bytes = size + offset;
        const region_size = stack_base_virtual_address - stack_pages_below_base * Constants.frame_size - linear_frame_buffer_virtual_address;
        if (bytes > region_size or fb.fb_linear_address + size > @as(u64, 1) << 32)
            return error.InvalidFramebuffer;
        const physical_address: u32 = @intCast(fb.fb_linear_address);
        const physical_base = physical_address & ~@as(u32, 0xFFF);
        const num_pages: u32 = @intCast((bytes + 0xFFF) / 0x1000);
        for (0..num_pages) |i| {
            const n: u32 = @intCast(i);
            try self.addMapping((linear_frame_buffer_virtual_address >> 12) + n, (physical_base >> 12) + n, allocator);
        }
        return linear_frame_buffer_virtual_address + offset;
    }
};

pub const Process = struct {
    pid: u32,
    parent_pid: ?u32,
    waiting_for_pid: ?u32,
    exit_code: i32,
    waited: bool,
    next_process: ?*Process,
    entry_point: u32, // wont need this remove it later when the starting point will be defined when it gets schedules or do i still need it?
    initial_user_esp: u32,
    status: Status,
    page_directory: *PageDirectory, // owns the page directory
    saved_esp: u32,
    kernel_stack_base: u32,
    kernel_stack_top: u32,
    sbrk: u32,
    brk: u32,
    start_time_ms: u64,
    open_files: [max_open_files]?*File,
    allocator: std.mem.Allocator,
    ticks_allocated: u32,
    ticks_remaining: u32,
    waiter_ref_count: u32,

    pub fn destroy(self: *Process) !void {
        const flags = irq_save();
        var link = &processes;
        while (link.*) |process| {
            if (process == self) {
                link.* = process.next_process;
                break;
            }
            link = &process.next_process;
        }
        irq_restore(flags);
        Context.ctx.allocator.destroy(self.page_directory);
        Context.ctx.frame_allocator.freeVaddrFrames(self.kernel_stack_base, frames_per_kernel_stack);
        for (self.open_files) |file| {
            if (file) |f| f.close(self.allocator);
        }
        self.allocator.destroy(self);
    }

    pub fn create(entry_point: u32, start_time_ms: u64, process_file_size: usize, image_end: u32, initial_user_esp: u32, page_directory: *PageDirectory, allocator: std.mem.Allocator, quantum: u32) !*Process {
        const process = try allocator.create(Process);

        const open_fds = [_]?*File{null} ** max_open_files;

        // no std in or stdout for now, once pty is back then we can point every process to the slave side
        // open_fds[0] = try Context.ctx.vfs.open("tty0", OpenFlags.rdwr, allocator);
        // open_fds[1] = try Context.ctx.vfs.open("tty1", OpenFlags.rdwr, allocator);

        const heap_start: u32 = @max(
            std.mem.alignForward(u32, @intCast(process_start_virtual_address + process_file_size + 0x1000), 0x1000),
            std.mem.alignForward(u32, image_end, 0x1000),
        );

        // this should be inside of a member method
        const base = Context.ctx.frame_allocator.allocateConsecutiveFrames(frames_per_kernel_stack);
        const kernel_stack_current = prepareKernelStack(base + kernel_stack_size, &taskEntry);

        const flags = irq_save();
        process.* = .{
            .pid = next_pid,
            .parent_pid = null,
            .waiting_for_pid = null,
            .exit_code = 0,
            .waited = false,
            .next_process = processes,
            .entry_point = entry_point,
            .initial_user_esp = initial_user_esp,
            .status = .Ready,
            .kernel_stack_base = base,
            .kernel_stack_top = base + kernel_stack_size,
            .saved_esp = kernel_stack_current,
            .page_directory = page_directory,
            .ticks_remaining = quantum,
            .ticks_allocated = quantum,
            .sbrk = heap_start,
            .brk = heap_start,
            .start_time_ms = start_time_ms,
            .open_files = open_fds,
            .waiter_ref_count = 0,
            .allocator = allocator,
        };
        next_pid += 1;
        processes = process;
        irq_restore(flags);
        return process;
    }

    pub fn addWaiterRef(self: *Process) void {
        self.waiter_ref_count += 1;
    }

    pub fn removeWaiterRef(self: *Process) void {
        self.waiter_ref_count -= 1;
    }

    pub fn createKernelProcess(
        quantum: u32,
        entry_point: ?*const fn () callconv(.c) noreturn,
    ) Process {
        const kernel_stack_base = if (entry_point != null)
            Context.ctx.frame_allocator.allocateConsecutiveFrames(frames_per_kernel_stack)
        else
            @intFromPtr(&stack_bottom);
        const kernel_stack_top = if (entry_point != null)
            kernel_stack_base + kernel_stack_size
        else
            @intFromPtr(&stack_top);
        return .{
            .pid = 0,
            .parent_pid = null,
            .waiting_for_pid = null,
            .exit_code = 0,
            .waited = false,
            .next_process = null,
            .entry_point = 0,
            .initial_user_esp = 0,
            .status = .Running,
            .page_directory = @ptrCast(&initial_page_dir),
            .saved_esp = if (entry_point != null)
                prepareKernelStack(kernel_stack_top, entry_point.?)
            else
                0,
            .kernel_stack_base = kernel_stack_base,
            .kernel_stack_top = kernel_stack_top,
            .ticks_allocated = quantum,
            .ticks_remaining = quantum,
            .allocator = Context.ctx.allocator,
            .sbrk = 0,
            .brk = 0,
            .waiter_ref_count = 0,
            .start_time_ms = Context.ctx.timer.getMillis(),
            .open_files = .{null} ** max_open_files,
        };
    }

    pub fn getFile(self: *Process, fd: u32) ?*File {
        if (fd >= max_open_files) return null;
        return self.open_files[fd];
    }

    pub fn addFile(self: *Process, file: *File) ?u32 {
        for (first_free_fd..max_open_files) |fd| {
            if (self.open_files[fd] == null) {
                self.open_files[fd] = file;
                return @intCast(fd);
            }
        }
        return null;
    }

    pub fn closeFile(self: *Process, fd: u32) !void {
        const file = self.getFile(fd) orelse return error.BadFileDescriptor;
        self.open_files[fd] = null;
        file.close(self.allocator);
    }

    pub fn setBrk(self: *Process, new_brk: u32) bool {
        if (new_brk < self.sbrk or new_brk >= shared_buffer_start) return false;
        self.brk = new_brk;
        return true;
    }

    pub fn isUserRangeValid(self: *const Process, addr: u32, len: u32) bool {
        if (len == 0) return true;
        const end = std.math.add(u32, addr, len) catch return false;
        if (end > user_space_end) return false;
        var page = addr >> 12;
        const last_page = (end - 1) >> 12;
        while (page <= last_page) : (page += 1) {
            if (self.page_directory.lookup(page) != null) continue;
            const page_start = page << 12;
            if (page_start + 0xFFF >= self.sbrk and page_start <= self.brk) continue;
            return false;
        }
        return true;
    }

    pub fn userBuffer(self: *const Process, addr: u32, len: u32) ?[]u8 {
        if (len == 0 or !self.isUserRangeValid(addr, len)) return null;
        const ptr: [*]u8 = @ptrFromInt(addr);
        return ptr[0..len];
    }

    pub fn userString(self: *const Process, addr: u32, max_len: u32) ?[]const u8 {
        var len: u32 = 0;
        while (len < max_len) : (len += 1) {
            const byte_addr = std.math.add(u32, addr, len) catch return null;
            if (!self.isUserRangeValid(byte_addr, 1)) return null;
            const ptr: [*]const u8 = @ptrFromInt(addr);
            if (ptr[len] == 0) return ptr[0..len];
        }
        return null;
    }

    pub fn prepareKernelStack(stack_ptr: u32, entry: *const fn () callconv(.c) noreturn) u32 {
        var sp: [*]u32 = @ptrFromInt(stack_ptr);
        sp -= 1;
        sp[0] = 0; // fake return address for entry
        sp -= 1;
        sp[0] = @intFromPtr(entry); // popped by 'ret' in switch_context
        sp -= 1;
        sp[0] = 0; // ebp
        sp -= 1;
        sp[0] = 0; // ebx
        sp -= 1;
        sp[0] = 0; // esi
        sp -= 1;
        sp[0] = 0; // edi (first pop)
        return @intFromPtr(sp);
    }
};

pub export fn taskEntry() callconv(.c) noreturn {
    const executing_process = Context.ctx.scheduler.executing_process orelse
        @panic("taskEntry was entered before a process was scheduled!");
    switch_to_user_mode_process(executing_process.entry_point, executing_process.initial_user_esp);
    unreachable;
}

var next_pid: u32 = 1;
var processes: ?*Process = null;

// Called with interrupts disabled by syscall dispatch.
pub fn findProcess(pid: u32) ?*Process {
    var current = processes;
    while (current) |process| : (current = process.next_process) {
        if (process.pid == pid and process.status != .Terminated) return process;
    }
    return null;
}

pub fn findProcessIncludingTerminated(pid: u32) ?*Process {
    var current = processes;
    while (current) |process| : (current = process.next_process) {
        if (process.pid == pid) return process;
    }
    return null;
}

pub fn page_fault_handler(faulting_address: u32) i32 {
    const proc = Context.ctx.scheduler.executing_process orelse return -1;
    // We need the context allocator because this is executed in an interrupt
    if (faulting_address <= proc.brk and faulting_address >= proc.sbrk) {
        const new_page_frame_vaddr = Context.ctx.frame_allocator.allocateFrame();
        const frame: [*]u8 = @ptrFromInt(new_page_frame_vaddr);
        @memset(frame[0..Constants.frame_size], 0);
        proc.page_directory.addMapping(faulting_address >> 12, Constants.virtToPhys(new_page_frame_vaddr) >> 12, Context.ctx.allocator) catch return -1;
        return 0;
    }
    @panic("A page fault occured outside of the heap, this cannot be handled by the kernel!");
}

pub fn elf32_parse_file(file_name: []const u8, allocator: std.mem.Allocator, arguments: []const []const u8) !*Process {
    const exec_file_inode = try Context.ctx.vfs.obese_fs.lookupPath(file_name, allocator);
    if (exec_file_inode.kind != .file) return error.InvalidElf;

    const file = try Context.ctx.vfs.open(file_name, OpenFlags.rdonly, allocator);
    defer file.close(allocator);
    const file_data = try allocator.alignedAlloc(u8, .of(Elf.Elf32Phdr), exec_file_inode.size);
    defer allocator.free(file_data);

    var file_offset: usize = 0;
    while (file_offset < file_data.len) {
        const count = try file.read(file_data[file_offset..]);
        if (count == 0) return error.TruncatedElf;
        file_offset += count;
    }

    if (file_data.len < @sizeOf(Elf.Elf32Ehdr)) return error.InvalidElf;
    const file_base = @intFromPtr(file_data.ptr);
    const header: *const Elf.Elf32Ehdr = @ptrCast(file_data.ptr);
    if (!std.mem.eql(u8, header.e_ident[0..4], "\x7fELF") or header.e_ident[4] != 1) {
        return error.InvalidElf;
    }

    // Create the address space.
    const page_directory = try allocator.create(PageDirectory);
    _ = page_directory.init();

    const phdr: [*]const Elf.Elf32Phdr = @ptrFromInt(
        file_base + header.e_phoff,
    );

    var image_end: u32 = 0;
    for (phdr[0..header.e_phnum]) |segment| {
        if (segment.p_type != Elf.ProgramHeaderType.Load) continue;

        const start = segment.p_vaddr;
        const end = start + segment.p_memsz;
        if (end > shared_buffer_start) return error.InvalidElf;
        image_end = @max(image_end, end);

        const first_page = start / Constants.frame_size;
        const last_page = (end + 4095) / Constants.frame_size;

        for (first_page..last_page) |page| {
            // A page shared with a previous segment keeps its frame and contents.
            var frame: u32 = undefined;
            if (page_directory.lookup(@intCast(page))) |existing| {
                frame = Constants.physToVirt(existing * Constants.frame_size);
            } else {
                frame = Context.ctx.frame_allocator.allocateFrame();
                const frame_zero: [*]u8 = @ptrFromInt(frame);
                @memset(frame_zero[0..Constants.frame_size], 0);
                try page_directory.addMapping(@intCast(page), Constants.virtToPhys(frame) / Constants.frame_size, allocator);
            }

            const frame_ptr: [*]u8 = @ptrFromInt(frame);

            const page_start = page * Constants.frame_size;
            const copy_start = @max(page_start, start);
            const copy_end = @min(page_start + Constants.frame_size, start + segment.p_filesz);

            if (copy_start >= copy_end) continue;

            const bytes = copy_end - copy_start;
            const source_offset = segment.p_offset + copy_start - start;
            const dest_offset = copy_start - page_start;

            const source: [*]const u8 = @ptrFromInt(file_base + source_offset);

            @memcpy(
                frame_ptr[dest_offset..][0..bytes],
                source[0..bytes],
            );
        }
    }

    // User stack, the initial esp is set by switch_to_user_mode_process.
    const stack_first_page = (stack_base_virtual_address >> 12) - stack_pages_below_base;
    for (0..stack_pages_below_base + stack_pages_above_base) |i| {
        const stack_frame = Context.ctx.frame_allocator.allocateFrame();
        const stack_ptr: [*]u8 = @ptrFromInt(stack_frame);
        @memset(stack_ptr[0..Constants.frame_size], 0);
        try page_directory.addMapping(stack_first_page + @as(u32, @intCast(i)), Constants.virtToPhys(stack_frame) / Constants.frame_size, allocator);
    }

    const user_esp = try initializeUserStack(page_directory, arguments);
    return try Process.create(header.e_entry, Context.ctx.timer.getMillis(), exec_file_inode.size, image_end, user_esp, page_directory, allocator, 10);
}

fn initializeUserStack(page_directory: *PageDirectory, arguments: []const []const u8) !u32 {
    if (arguments.len > max_process_arguments) return error.TooManyArguments;

    var stack_pointer: u32 = initial_user_stack_pointer;
    var argument_pointers: [max_process_arguments]u32 = undefined;

    var index = arguments.len;
    while (index > 0) {
        index -= 1;
        const argument = arguments[index];
        if (argument.len > max_process_argument_length) return error.ArgumentTooLong;
        const length: u32 = @intCast(argument.len);
        stack_pointer -= length + 1;
        try writeUserMemory(page_directory, stack_pointer, argument);
        try writeUserMemory(page_directory, stack_pointer + length, &.{0});
        argument_pointers[index] = stack_pointer;
    }

    stack_pointer &= ~@as(u32, 3);
    stack_pointer -= @sizeOf(u32);
    try writeStackWord(page_directory, stack_pointer, 0);

    index = arguments.len;
    while (index > 0) {
        index -= 1;
        stack_pointer -= @sizeOf(u32);
        try writeStackWord(page_directory, stack_pointer, argument_pointers[index]);
    }

    stack_pointer -= @sizeOf(u32);
    try writeStackWord(page_directory, stack_pointer, @intCast(arguments.len));
    return stack_pointer;
}

fn writeStackWord(page_directory: *PageDirectory, address: u32, value: u32) !void {
    var bytes: [@sizeOf(u32)]u8 = undefined;
    std.mem.writeInt(u32, &bytes, value, .little);
    try writeUserMemory(page_directory, address, &bytes);
}

fn writeUserMemory(page_directory: *PageDirectory, address: u32, bytes: []const u8) !void {
    var written: usize = 0;
    while (written < bytes.len) {
        const current_address = std.math.add(u32, address, @intCast(written)) catch return error.InvalidStackAddress;
        const frame = page_directory.lookupWritableUser(current_address >> 12) orelse return error.InvalidStackAddress;
        const page_offset: usize = current_address & 0xFFF;
        const count = @min(bytes.len - written, Constants.frame_size - page_offset);
        const physical_address = frame * Constants.frame_size + @as(u32, @intCast(page_offset));
        const destination: [*]u8 = @ptrFromInt(Constants.physToVirt(physical_address));
        @memcpy(destination[0..count], bytes[written..][0..count]);
        written += count;
    }
}
