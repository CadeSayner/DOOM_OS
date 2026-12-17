const std = @import("std");

const Extention = enum {
    Bmp,
};

pub fn getExtension(path: []const u8) ?Extention {
    const ext = std.fs.path.extension(path);
    if(std.ascii.eqlIgnoreCase(ext, ".bmp")) {
        return Extention.Bmp;
    }
    return null;
}