//load image
//checks the file type and loads depending on that returns an Image which can be used for rendering
const Bmp32Bit = @import("bmp32.zig").TopDownBmp32;
const Surface = @import("root.zig").Surface;
const std = @import("std");
const os = @import("doom_os");
const Path = os.Path;

pub const Image = struct {
    implementation: union(enum) {
        Bmp32Bit: Bmp32Bit,
    },

    pub fn load(allocator: std.mem.Allocator, path: []const u8) !Image {
        const extension = Path.getExtension(path) orelse return error.UnsupportedFileType;
        switch (extension) {
            .Bmp => {
                const bmp = try Bmp32Bit.loadTopDown32BitBmp(allocator, path);
                return Image{
                    .implementation = .{ .Bmp32Bit = bmp },
                };
            },
        }
    }

    pub fn surface(self: *Image, allocator: std.mem.Allocator) !Surface {
        return switch (self.implementation) {
            .Bmp32Bit => self.implementation.Bmp32Bit.surface(allocator),
        };
    }

    pub fn deinit(self: *Image, allocator: std.mem.Allocator) void {
        switch (self.implementation) {
            .Bmp32Bit => |*bmp| bmp.deinit(allocator),
        }
    }
};
