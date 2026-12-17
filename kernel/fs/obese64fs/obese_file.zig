const std = @import("std");
const File = @import("../vfs/vfs.zig").File;
const Inode = @import("../vfs/vfs.zig").Inode;
const Obese64Fs = @import("obese.zig").Obese64Fs;

pub const ObeseFile = struct {
    filesystem: *Obese64Fs,
    inode: Inode,
    offset: u64 = 0,
    allocator: std.mem.Allocator,

    pub fn getDescriptor(filesystem: *Obese64Fs, inode: Inode, allocator: std.mem.Allocator) !*File {
        const file = try allocator.create(File);
        file.* = .{ .implementation = .{ .obese_file = .{
            .filesystem = filesystem,
            .inode = inode,
            .allocator = allocator,
        } } };
        return file;
    }

    pub fn read(self: *ObeseFile, buffer: []u8) !usize {
        const count = try self.filesystem.read(self.inode, self.offset, buffer, self.allocator);
        self.offset += count;
        return count;
    }

    pub fn write(self: *ObeseFile, buffer: []const u8) !usize {
        _ = self;
        _ = buffer;
        return error.NotImplemented;
    }

    pub fn seek(self: *ObeseFile, offset: i32, whence: File.Whence) !u32 {
        const base: i64 = switch (whence) {
            .set => 0,
            .cur => @intCast(self.offset),
            .end => @intCast(self.inode.size),
        };
        const position = base + offset;
        if (position < 0 or position > self.inode.size) return error.InvalidSeek;
        self.offset = @intCast(position);
        return @intCast(position);
    }

    pub fn close(self: *ObeseFile, allocator: std.mem.Allocator) void {
        _ = self;
        _ = allocator;
    }
};
