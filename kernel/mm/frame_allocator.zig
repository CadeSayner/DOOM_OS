const Grub = @import("../lib/grub.zig");
const Constants = @import("../lib/constants.zig");
const std = @import("std");

const max_physical_frames = Constants.max_physical_frames;
const kernel_offset = 0xC0000000;
const frame_size = Constants.frame_size; // Assuming a frame size of 4KB

pub const FrameAllocator = struct {
    const Self = @This();
    var mmap: [max_physical_frames]bool = [_]bool{true} ** max_physical_frames;
    initial_allocation_frame: u32 = undefined,

    pub fn init(initial_frame: u32, info: *const Grub.MultibootInfo) Self {
        if (info.flags & (1 << 6) == 0) @panic("GRUB did not provide a memory map");
        const mmap_end = std.math.add(u32, info.mmap_addr, info.mmap_length) catch @panic("Invalid GRUB memory map");
        if (mmap_end > Constants.direct_map_bytes) @panic("GRUB memory map is outside the direct map");
        @memset(&Self.mmap, true);

        // Mark available ranges first, then let reserved ranges override them.
        for (0..2) |pass| {
            var pos = info.mmap_addr;
            while (pos < mmap_end) {
                if (mmap_end - pos < @sizeOf(Grub.MultibootMmapEntry)) @panic("Invalid GRUB memory map entry");
                const entry: *align(1) const Grub.MultibootMmapEntry = @ptrFromInt(Constants.physToVirt(pos));
                const entry_size = std.math.add(u32, entry.size, 4) catch @panic("Invalid GRUB memory map entry");
                if (entry_size < @sizeOf(Grub.MultibootMmapEntry) or entry_size > mmap_end - pos)
                    @panic("Invalid GRUB memory map entry");
                const available = entry.typ == Grub.MultibootMemoryType.Available;
                if (available == (pass == 0)) {
                    const start = (@as(u64, entry.addr_high) << 32) | entry.addr_low;
                    const length = (@as(u64, entry.len_high) << 32) | entry.len_low;
                    const end = @min(start +| length, Constants.direct_map_bytes);
                    if (start < end) {
                        const first = if (available)
                            (start + frame_size - 1) / frame_size
                        else
                            start / frame_size;
                        const last = if (available)
                            end / frame_size
                        else
                            (end + frame_size - 1) / frame_size;
                        var frame = @max(first, initial_frame);
                        while (frame < last) : (frame += 1) {
                            Self.mmap[@intCast(frame - initial_frame)] = !available;
                        }
                    }
                }
                pos += entry_size;
            }
        }
        var usable_frames: u32 = 0;
        for (&Self.mmap) |allocated| {
            if (!allocated) usable_frames += 1;
        }
        std.log.info("Usable allocator memory: {d} MiB", .{usable_frames / 256});
        return .{
            .initial_allocation_frame = initial_frame,
        };
    }

    pub fn allocateFrame(self: *Self) u32 {
        for (&Self.mmap, 0..) |*page, frame_no| {
            if (!page.*) {
                page.* = true;
                return self.frameNoToKernelVirtualAddress(@intCast(frame_no));
            }
        }
        @panic("No free frames available");
    }

    pub fn allocateConsecutiveFrames(self: *Self, count: u32) u32 {
        if (count == 0) @panic("Cannot allocate 0 frames");

        var run: u32 = 0;
        var start: usize = 0;

        for (&Self.mmap, 0..) |allocated, i| {
            if (allocated) {
                run = 0;
                start = i + 1;
                continue;
            }
            run += 1;
            if (run == count) {
                for (start..start + count) |f| Self.mmap[f] = true;
                return self.frameNoToKernelVirtualAddress(@intCast(start));
            }
        }
        @panic("No sufficient consecutive frames available");
    }

    pub fn freeFrame(frameNo: u32) void {
        Self.mmap[@intCast(frameNo)] = false;
    }

    pub fn freeVaddrFrame(self: *Self, vaddr: u32) void {
        const frame_no = self.kernelVirtualAddressToFrameNo(vaddr);
        Self.mmap[@intCast(frame_no)] = false;
    }

    pub fn freeVaddrFrames(self: *Self, vaddr: u32, count: u32) void {
        const first: usize = self.kernelVirtualAddressToFrameNo(vaddr);
        for (first..first + count) |f| Self.mmap[f] = false;
    }

    fn kernelVirtualAddressToFrameNo(self: *const Self, vaddr: u32) u32 {
        return @intCast((vaddr - kernel_offset) / frame_size - self.initial_allocation_frame);
    }

    fn frameNoToKernelVirtualAddress(self: *const Self, frameNo: u32) u32 {
        return self.virtualAddressToKernelAddress(self.frameNumberToVaddr(self.initial_allocation_frame + frameNo));
    }

    fn virtualAddressToKernelAddress(_: *const Self, vaddr: u32) u32 {
        return kernel_offset + vaddr;
    }

    fn frameNumberToVaddr(_: *const Self, frameNo: u32) u32 {
        return @intCast(frameNo * frame_size);
    }
};
