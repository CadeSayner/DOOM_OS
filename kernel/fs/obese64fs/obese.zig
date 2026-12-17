const std = @import("std");
const BlockDriver = @import("../../drivers/ata_pio.zig");

const ChonkTable = [FAT_BLOCKS * BlockDriver.sector_size / 8]u64;

pub const MAGIC = "OBESE_64";
pub const EOC: u64 = 0xFFFF_FFFF_FFFF_FFFF;
pub const FREE_CLUSTER: u64 = 0x0000_0000_0000_0000;
pub const FAT_BLOCKS = 128;
pub const FLAG_FILE: u64 = 1 << 0;
pub const FLAG_DIR: u64 = 1 << 1;
pub const FLAG_USED: u64 = 1 << 2;

pub const NAME_LEN = 64;
pub const RESERVED_DIR_BYTES = 32;

pub const Superblock = extern struct {
    magic: [8]u8,
    block_size: u64,
    cluster_size: u64,
    fat_start_block: u64,
    data_start_block: u64,
    root_start_cluster: u64,
    total_clusters: u64,
    flags: u64,

    pub fn isValidMagic(self: *const Superblock) bool {
        return std.mem.eql(u8, &self.magic, MAGIC);
    }
};

pub const DirEntry = extern struct {
    name: [NAME_LEN]u8,
    size: u64,
    start_cluster: u64,
    mtime: u64,
    flags: u64,
    reserved: [RESERVED_DIR_BYTES]u8,

    pub fn isUsed(self: *const DirEntry) bool {
        return (self.flags & FLAG_USED) != 0;
    }

    pub fn isDir(self: *const DirEntry) bool {
        return (self.flags & FLAG_DIR) != 0;
    }

    pub fn isFile(self: *const DirEntry) bool {
        return (self.flags & FLAG_FILE) != 0;
    }

    pub fn nameSlice(self: *const DirEntry) []const u8 {
        const end = std.mem.indexOfScalar(u8, &self.name, 0) orelse NAME_LEN;
        return self.name[0..end];
    }
};

pub const Obese64Fs = struct {
    super_block: Superblock,
    chonk_table: *ChonkTable,

    pub fn init(allocator: std.mem.Allocator) !Obese64Fs {
        var first_sector_buffer: [512]u8 = undefined;
        try BlockDriver.readSector(0, &first_sector_buffer);
        const sb = std.mem.bytesToValue(Superblock, first_sector_buffer[0..@sizeOf(Superblock)]);
        std.log.info("Superblock magic header, {s}", .{sb.magic});

        // trying to parse the chonk table
        std.log.info("The chonk table is loading...", .{});
        const chonk_table = try allocator.create(ChonkTable);
        errdefer allocator.destroy(chonk_table);

        const bytes = std.mem.sliceAsBytes(chonk_table); // chonk_table is *[N]u64, works via coercion to slice
        for (0..FAT_BLOCKS) |i| {
            const dst = bytes[i * BlockDriver.sector_size ..][0..BlockDriver.sector_size];
            try BlockDriver.readSector(@intCast(sb.fat_start_block + i), dst);
        }
        if (!sb.isValidMagic()) {
            return error.InvalidMagic;
        }
        std.log.info("{any}", .{chonk_table});
        return .{ .super_block = sb, .chonk_table = chonk_table };
    }

    pub fn deinit(self: *Obese64Fs, allocator: std.mem.Allocator) void {
        allocator.destroy(self.chonk_table);
    }
};
