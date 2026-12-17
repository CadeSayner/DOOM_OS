const Port = @import("port.zig");

pub const sector_size = 512;
const max_sectors_per_request: usize = 255;
const lba28_limit: u32 = 0x1000_0000;
const max_poll_attempts: usize = 1_000_000;

const data_port: u16 = 0x1F0;
const sector_count_port: u16 = 0x1F2;
const lba_low_port: u16 = 0x1F3;
const lba_mid_port: u16 = 0x1F4;
const lba_high_port: u16 = 0x1F5;
const drive_head_port: u16 = 0x1F6;
const status_port: u16 = 0x1F7;
const command_port: u16 = 0x1F7;
const alternate_status_port: u16 = 0x3F6;

extern fn irq_save() u32;
extern fn irq_restore(flags: u32) void;

pub fn readSector(lba: u32, buffer: *[sector_size]u8) !void {
    return readSectors(lba, buffer);
}

pub fn readSectors(lba: u32, buffer: []u8) !void {
    if (buffer.len == 0) return;
    if (buffer.len % sector_size != 0) return error.InvalidBufferLength;

    const sector_count = buffer.len / sector_size;
    if (sector_count > max_sectors_per_request) return error.TooManySectors;

    const sectors: u32 = @intCast(sector_count);
    if (lba >= lba28_limit or sectors > lba28_limit - lba) return error.UnsupportedLba;

    // Keep this early single-core driver from being re-entered by a timer preemption.
    const flags = irq_save();
    defer irq_restore(flags);

    Port.outb(drive_head_port, 0xE0 | @as(u8, @truncate(lba >> 24)));
    for (0..4) |_| {
        _ = Port.inb(alternate_status_port);
    }
    try waitNotBusy();

    Port.outb(sector_count_port, @intCast(sector_count));
    Port.outb(lba_low_port, @truncate(lba));
    Port.outb(lba_mid_port, @truncate(lba >> 8));
    Port.outb(lba_high_port, @truncate(lba >> 16));
    Port.outb(command_port, 0x20);

    for (0..sector_count) |sector_index| {
        try waitForData();
        const base = sector_index * sector_size;
        for (0..sector_size / 2) |word_index| {
            const word = Port.inw(data_port);
            buffer[base + word_index * 2] = @truncate(word);
            buffer[base + word_index * 2 + 1] = @truncate(word >> 8);
        }
    }

    try waitNotBusy();
}

fn waitNotBusy() !void {
    var attempts: usize = 0;
    while (attempts < max_poll_attempts) : (attempts += 1) {
        const status = Port.inb(status_port);
        if (status == 0 or status == 0xFF) return error.NoDevice;
        if (status & 0x80 != 0) continue;
        if (status & 0x01 != 0) return error.DeviceError;
        if (status & 0x20 != 0) return error.DeviceFault;
        return;
    }
    return error.Timeout;
}

fn waitForData() !void {
    var attempts: usize = 0;
    while (attempts < max_poll_attempts) : (attempts += 1) {
        const status = Port.inb(status_port);
        if (status == 0 or status == 0xFF) return error.NoDevice;
        if (status & 0x80 != 0) continue;
        if (status & 0x01 != 0) return error.DeviceError;
        if (status & 0x20 != 0) return error.DeviceFault;
        if (status & 0x08 != 0) return;
    }
    return error.Timeout;
}
