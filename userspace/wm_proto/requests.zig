const Common = @import("common.zig");
const Point = Common.Point;
const Size = Common.Size;

pub const Kind = enum(u16) {
    CreateWindow = 0,
    Damage = 3,
};

pub const CreateWindow = extern struct {
    pub const kind = Kind.CreateWindow;
    position: Point,
    pid: u32,
    size: Size,
};

pub const Damage = extern struct {
    point: Point,
    size: Size,
};
