const std = @import("std");

pub fn assembleWithNasm(b: *std.Build, src_path: []const u8) std.Build.LazyPath {
    const nasm = b.addSystemCommand(&.{ "nasm", "-f", "elf32" });
    nasm.addFileArg(b.path(src_path));
    nasm.addArg("-o");
    const safe_name = b.allocator.dupe(u8, src_path) catch @panic("OOM");
    for (safe_name) |*ch| {
        if (ch.* == '/' or ch.* == '\\' or ch.* == '.') ch.* = '_';
    }
    return nasm.addOutputFileArg(b.fmt("{s}.o", .{safe_name}));
}
