const std = @import("std");

const Allocator = std.mem.Allocator;
const ObeseFile = @import("../obese64fs/obese_file.zig").ObeseFile;
const Obese64Fs = @import("../obese64fs/obese.zig").Obese64Fs;
const Ps2 = @import("../../drivers/ps2.zig");
const CharacterDevice = @import("character_device.zig");
const Ps2CharacterDevice = CharacterDevice.CharacterDevice(Ps2.KeyEvent);
const Ps2CharacterDeviceFile = CharacterDevice.CharacterDeviceFile(Ps2.KeyEvent);
const Ps2Mouse = @import("../../drivers/ps2_mouse.zig");
const Ps2MouseCharacterDevice = CharacterDevice.CharacterDevice(Ps2Mouse.MouseEvent);
const Ps2MouseCharacterDeviceFile = CharacterDevice.CharacterDeviceFile(Ps2Mouse.MouseEvent);
const Socket = @import("../../ipc/socket/socket.zig").Socket;
const Pty = @import("pty.zig").Pty;
const PtyFile = @import("pty.zig").PtyFile;
const PtyRole = @import("pty.zig").PtyRole;
const Poll = @import("poll.zig");
const OpenFlags = @import("../../syscalls/io.zig").OpenFlags;

var last_ino: usize = 0;

pub const Inode = struct {
    inode_number: usize,
    kind: Kind,
    size: usize,
    start_cluster: ?u64,
    device: ?Device = null,
    refs: usize = 0,
    nlinks: usize = 0,
    pub const Kind = enum { file, directory, device };

    pub fn init(kind: Kind, size: usize, start_cluster: ?u64) Inode {
        last_ino += 1;
        return .{ .inode_number = last_ino, .kind = kind, .size = size, .start_cluster = start_cluster };
    }

    pub fn addLink(self: *Inode) void {
        self.nlinks += 1;
    }

    pub fn removeLink(self: *Inode, allocator: std.mem.Allocator) void {
        self.nlinks -= 1;
        if (self.nlinks == 0 and self.refs == 0) {
            allocator.destroy(self);
        }
    }

    pub fn addRef(self: *Inode) void {
        self.refs += 1;
    }

    pub fn removeRef(self: *Inode, allocator: std.mem.Allocator) void {
        self.refs -= 1;
        if (self.nlinks == 0 and self.refs == 0) {
            allocator.destroy(self);
        }
    }
};

pub const Device = union(enum) {
    ps2_event_char: *Ps2CharacterDevice,
    mouse_event_char: *Ps2MouseCharacterDevice,
    pty: *Pty,
    null: void,
    zero: void,
};

pub const Dentry = struct {
    name: []const u8,
    inode: *Inode,
    next: ?*Dentry = null,
};

// Represents an open file in the vfs, every type of implementation should provide a function which creates this type
pub const File = struct {
    implementation: Implementation,

    pub const Implementation = union(enum) {
        obese_file: ObeseFile,
        pty: PtyFile,
        ps2_char_file: Ps2CharacterDeviceFile,
        ps2_mouse_char_file: Ps2MouseCharacterDeviceFile,
        socket: *Socket,
    };

    pub fn read(self: *File, buffer: []u8) !usize {
        return switch (self.implementation) {
            .obese_file => |*file| file.read(buffer),
            .ps2_char_file => |*char| if (buffer.len < @sizeOf(Ps2.KeyEvent)) error.BadBufferAddress else char.read(@ptrCast(buffer)),
            .ps2_mouse_char_file => |*char| if (buffer.len < @sizeOf(Ps2Mouse.MouseEvent)) error.BadBufferAddress else char.read(@ptrCast(buffer)),
            .pty => |*pty| pty.read(buffer),
            .socket => |socket| socket.read(buffer),
        };
    }

    pub fn poll(self: *File, events: u16, table: ?*Poll.PollTable) u16 {
        return switch (self.implementation) {
            .obese_file => events & (Poll.IN | Poll.OUT),
            .ps2_char_file => |*char| char.poll(events, table),
            .ps2_mouse_char_file => |*char| char.poll(events, table),
            .socket => |socket| socket.poll(events, table),
            .pty => |*pty| pty.poll(events, table),
        };
    }

    pub fn write(self: *File, buffer: []const u8) !usize {
        return switch (self.implementation) {
            .obese_file => |*file| file.write(buffer),
            .ps2_char_file => error.NotImplemented,
            .ps2_mouse_char_file => error.NotImplemented,
            .socket => |socket| socket.write(buffer),
            .pty => |*pty| pty.write(buffer),
        };
    }

    pub fn discardPendingInput(self: *File) void {
        switch (self.implementation) {
            .pty => |*pty| pty.discardPendingInput(),
            else => {},
        }
    }

    pub fn setInputEcho(self: *File, enabled: bool) void {
        switch (self.implementation) {
            .pty => |*pty| pty.setInputEcho(enabled),
            else => {},
        }
    }

    pub const Whence = enum {
        set,
        cur,
        end,
    };
    pub fn seek(self: *File, offset: i32, whence: Whence) !u32 {
        return switch (self.implementation) {
            .obese_file => |*file| file.seek(offset, whence),
            .ps2_char_file => error.NotImplemented,
            .socket => error.NotImplemented,
            .ps2_mouse_char_file => error.NotImplemented,
            .pty => error.NotImplemented,
        };
    }

    pub fn close(self: *File, allocator: Allocator) void {
        // in future this should not be able to throw
        switch (self.implementation) {
            .ps2_char_file => |*char| {
                char.close(allocator);
            },
            .obese_file => |*file| {
                file.close(allocator);
            },
            .socket => |socket| {
                socket.close(allocator);
            },
            .ps2_mouse_char_file => |*char| {
                char.close(allocator);
            },
            .pty => |*pty| {
                pty.deinit(allocator);
                // the actual struct is not heap allocated and so does not need to be freed, it will just be removed from the
                // arraylist of File descriptors
            },
        }
        allocator.destroy(self);
    }
};

pub const Vfs = struct {
    allocator: Allocator,
    obese_fs: Obese64Fs,
    dentries: ?*Dentry = null,

    pub fn init(allocator: Allocator) !Vfs {
        return .{
            .allocator = allocator,
            .obese_fs = try Obese64Fs.init(allocator),
        };
    }

    // adds an inode to the vfs directly, the caller must provide a valid inode created by createInode
    pub fn addInode(self: *Vfs, name: []const u8, inode: *Inode) !*Inode {
        const dentry = try self.allocator.create(Dentry);
        dentry.* = .{
            .name = name,
            .inode = inode,
            .next = self.dentries,
        };
        inode.addLink();
        self.dentries = dentry;
        return inode;
    }

    // create an inode in the vfs
    pub fn createInode(self: *Vfs, kind: Inode.Kind, size: usize, start_cluster: ?u64) !*Inode {
        const inode = try self.allocator.create(Inode);
        inode.* = Inode.init(kind, size, start_cluster);
        return inode;
    }

    pub fn lookup(self: *Vfs, name: []const u8) ?*Inode {
        var dentry = self.dentries;
        while (dentry) |entry| {
            const clean_entry = std.mem.sliceTo(entry.name, 0);
            if (std.mem.eql(u8, clean_entry, name)) {
                return entry.inode;
            }
            dentry = entry.next;
        }
        return null;
    }

    // TODO: Instead of just freeing everything like this the inode should be reference counted, the dentry can be removed without incident
    pub fn removeEntry(self: *Vfs, name: []const u8) !void {
        var link = &self.dentries;
        while (link.*) |entry| {
            if (std.mem.eql(u8, entry.name, name)) {
                link.* = entry.next;
                self.allocator.free(entry.name);
                self.allocator.destroy(entry);
                entry.inode.removeLink();
                return;
            }
            link = &entry.next;
        }
        return error.NotFound;
    }

    pub fn open(self: *Vfs, name: []const u8, flags: u32, allocator: std.mem.Allocator) !*File {
        if (self.lookup(name)) |inode| {
            if (inode.kind == .device) {
                const device = inode.device orelse return error.DeviceNotFound;
                return switch (device) {
                    .ps2_event_char => |ps2_device| blk: {
                        const f = try ps2_device.getDescriptor(allocator, flags);
                        inode.addRef();
                        break :blk f;
                    },
                    .mouse_event_char => |ps2_mouse_device| blk: {
                        const f = try ps2_mouse_device.getDescriptor(allocator, flags);
                        inode.addRef();
                        break :blk f;
                    },
                    .pty => |ptyDevice| blk: {
                        const pty = PtyFile.init(ptyDevice, if (OpenFlags.has(flags, OpenFlags.masterpty)) PtyRole.master else PtyRole.slave);
                        inode.addRef();
                        const file = try allocator.create(File);
                        file.* = .{ .implementation = .{ .pty = pty } };
                        break :blk file;
                    },
                    .null => error.DeviceNotFound,
                    .zero => error.DeviceNotFound,
                };
            }
        }

        const inode = try self.obese_fs.lookupPath(name, allocator);
        return switch (inode.kind) {
            .file => try ObeseFile.getDescriptor(&self.obese_fs, inode, allocator),
            .directory => error.IsDirectory,
            .device => error.DeviceNotFound,
        };
    }

    pub fn ls(self: *Vfs, allocator: std.mem.Allocator) !std.ArrayList([]const u8) {
        var names: std.ArrayList([]const u8) = .empty;
        errdefer names.deinit(allocator);
        var dentry = self.dentries;
        while (dentry) |entry| {
            try names.append(allocator, entry.name);
            dentry = entry.next;
        }
        return names;
    }
};
