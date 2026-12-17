const std = @import("std");
const BlockDriver = @import("../../drivers/ata_pio.zig");
const Inode = @import("../vfs/vfs.zig").Inode;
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
    root: Inode,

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

        const root_inode: Inode = Inode.init(Inode.Kind.directory, 0, @intCast(sb.root_start_cluster));
        return .{ .super_block = sb, .chonk_table = chonk_table, .root = root_inode };
    }

    pub fn lookup(self: *Obese64Fs, parent: Inode, name: []const u8, allocator: std.mem.Allocator) !Inode {
        // walk the chonk table for the parent directory, if its not a directory complain
        if (parent.kind != Inode.Kind.directory) return error.NotADirectory;
        const current_cluster = parent.start_cluster;

        // go through every cluster and look for the direntry with the name
        while (current_cluster != EOC) {
            const cluster_bytes = try allocator.alloc(u8, self.super_block.cluster_size);
            defer allocator.free(cluster_bytes);
            try BlockDriver.readSectors(current_cluster, cluster_bytes);
            const dents: []DirEntry = std.mem.bytesAsSlice(DirEntry, cluster_bytes);
            // have it early return if hits an end of cluster marker basically
            for (dents) |entry| {
                if (std.mem.eql(u8, entry.nameSlice(), name)) {
                    if (entry.isDir()) {
                        return Inode.init(Inode.Kind.directory, 0, entry.start_cluster);
                    } else {
                        return Inode.init(Inode.Kind.file, entry.size, entry.start_cluster);
                    }
                }
            }
            current_cluster = self.chonk_table[current_cluster];
        }
    }

    pub fn read(self: Obese64Fs, inode: Inode, offset: u64, buffer: []u8, allocator: std.mem.Allocator) !usize {
        if (inode.kind != Inode.Kind.file) return error.NotAFile;
        if (offset >= inode.size) return 0; // EOF

        const cluster_size: u64 = self.super_block.cluster_size;
        const want: usize = @intCast(@min(buffer.len, inode.size - offset));

        const scratch = try allocator.alloc(u8, cluster_size);
        defer allocator.free(scratch);

        var current_cluster = inode.start_cluster orelse return error.CorruptFile;
        var skip = offset / cluster_size;
        while (skip > 0) : (skip -= 1) {
            if (current_cluster == EOC) return error.CorruptChain;
            current_cluster = self.chonk_table[current_cluster];
        }

        var in_cluster: usize = @intCast(offset % cluster_size); // only nonzero for the first cluster
        var bytes_read: usize = 0;

        while (bytes_read < want and current_cluster != EOC) {
            try BlockDriver.readSectors(self.clusterToLba(current_cluster), scratch);

            const n = @min(@as(usize, @intCast(cluster_size)) - in_cluster, want - bytes_read);
            @memcpy(buffer[bytes_read..][0..n], scratch[in_cluster..][0..n]);

            bytes_read += n;
            in_cluster = 0; // later clusters start at byte 0
            current_cluster = self.chonk_table[current_cluster];
        }

        return bytes_read;
    }

    /// Returns a caller-owned slice of all used dirents. Free with allocator.free().
    pub fn getDents(self: *Obese64Fs, directory: Inode, allocator: std.mem.Allocator) ![]DirEntry {
        if (directory.kind != Inode.Kind.directory) return error.NotADirectory;
        var current_cluster = directory.start_cluster orelse return error.CorruptFile;

        const cluster_bytes = try allocator.alignedAlloc(u8, .of(DirEntry), self.super_block.cluster_size);
        defer allocator.free(cluster_bytes);

        var all_dents: std.ArrayList(DirEntry) = .empty;
        errdefer all_dents.deinit(allocator);

        while (current_cluster != EOC) {
            try BlockDriver.readSectors(self.clusterToLba(current_cluster), cluster_bytes);

            const dents = std.mem.bytesAsSlice(DirEntry, cluster_bytes);
            for (dents) |e| {
                if (!e.isUsed()) continue;
                try all_dents.append(allocator, e);
            }

            current_cluster = self.chonk_table[current_cluster];
        }

        return all_dents.toOwnedSlice(allocator);
    }

    pub fn deinit(self: *Obese64Fs, allocator: std.mem.Allocator) void {
        allocator.destroy(self.chonk_table);
    }
};
