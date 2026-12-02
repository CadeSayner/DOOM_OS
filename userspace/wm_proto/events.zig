pub const Kind = enum(u16) {
    Resize = 1,
    WindowCreated = 2,
};

pub const Resize = extern struct {};

pub const WindowCreated = extern struct {
    pub const kind = Kind.WindowCreated;
    buffer_addr: usize,
    buffer_len: usize,
};
