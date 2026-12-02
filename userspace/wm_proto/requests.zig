const Common = @import("common.zig");

pub const CreateWindow = extern struct {
    pid: u32,
    width: u32,
    height: u32,
};
