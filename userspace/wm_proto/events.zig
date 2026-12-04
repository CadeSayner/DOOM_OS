pub const Kind = enum(u16) {
    Resize,
    WindowCreated,
};

pub const Resize = extern struct {};

pub const WindowCreated = extern struct {
    pub const kind = Kind.WindowCreated;
    buffer_addr: usize,
    buffer_len: usize,
    window_id: u32,
};
