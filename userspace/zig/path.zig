const std = @import("std");

const Extention = enum {
    Bmp,
};

pub fn getExtension(path: []const u8) ?Extention {
    const ext = std.fs.path.extension(path);
    std.log.info("The extension was {s}", .{ext});
    if(std.ascii.eqlIgnoreCase(ext, ".bmp")) {
        return Extention.Bmp;
    }
    return null;
}