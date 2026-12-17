pub const read = 0;
pub const write = 1;
pub const open = 2;
pub const close = 3;
pub const poll = 7;
pub const lseek = 8;
pub const getdents = 9;
pub const getpid = 20;
pub const execve = 11;
pub const spawn = 57;
pub const get_proc_uptime = 12;
pub const sleep = 13;
pub const exit = 40;
pub const map_fb = 42;
pub const framebuffer_info = 43;
pub const brk = 45;
pub const map_buffer = 46;
pub const kill = 55;
pub const waitpid = 56;
pub const get_system_uptime = 58;

// socket syscalls
pub const socket = 50;
pub const bind = 51;
pub const listen = 52;
pub const accept = 53;
pub const connect = 54;

pub const ESRCH: i32 = 3;
pub const ENOENT: i32 = 2;
pub const EBADF: i32 = 9;
pub const ENOMEM: i32 = 12;
pub const EFAULT: i32 = 14;
pub const ENODEV: i32 = 19;
pub const ENOTDIR: i32 = 20;
pub const EISDIR: i32 = 21;
pub const EINVAL: i32 = 22;
pub const EMFILE: i32 = 24;
pub const ENAMETOOLONG: i32 = 36;
pub const ESPIPE: i32 = 29;
pub const EPIPE: i32 = 32;
pub const ENOSYS: i32 = 38;
pub const ENOTSOCK: i32 = 88;
pub const EADDRINUSE: i32 = 98;
pub const EADDRNOTAVAIL: i32 = 99;
pub const ENETDOWN: i32 = 100;
pub const ENETUNREACH: i32 = 101;
pub const ECONNABORTED: i32 = 103;
pub const ECONNRESET: i32 = 104;
pub const ENOTCONN: i32 = 107;
pub const ECONNREFUSED: i32 = 111;

pub const std_in_file_no = 0;
pub const std_out_file_no = 1;

/// Maps a kernel error onto the negative errno the userland expects.
pub fn errnoOf(err: anyerror) i32 {
    return -switch (err) {
        error.FileNotFound => ENOENT,
        error.NotADirectory => ENOTDIR,
        error.IsDirectory => EISDIR,
        error.BadFileDescriptor => EBADF,
        error.InvalidSeek => EINVAL,
        error.QueueFull => EINVAL,
        error.Unsupported => ESPIPE,
        error.ReadOnlyFilesystem => EBADF,
        error.OutOfMemory => ENOMEM,
        error.NameTooLong => ENAMETOOLONG,

        // Connection / peer disconnect / state errors
        error.ConnectionClosed, error.BrokenPipe => EPIPE,
        error.ConnectionReset => ECONNRESET,
        error.ConnectionAborted => ECONNABORTED,
        error.NotConnected, error.InvalidSocketState => ENOTCONN,
        error.ConnectionRefused => ECONNREFUSED,
        error.NotListening => EINVAL,
        error.BadFileDescriptot => EBADF,
        error.BadBufferAddress => EFAULT,
        error.NotASocket => ENOTSOCK,
        error.AddressInUse => EADDRINUSE,
        error.ProcessNotFound => EINVAL,
        error.AddressNotAvailable => EADDRNOTAVAIL,
        error.NetworkDown => ENETDOWN,
        error.NetworkUnreachable => ENETUNREACH,

        else => EINVAL,
    };
}
