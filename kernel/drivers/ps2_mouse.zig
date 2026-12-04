const std = @import("std");
const Port = @import("port.zig");
const InterruptRegisters = @import("../arch/x86/idt.zig").InterruptRegisters;

const data_port: u16 = 0x60;

var packet: [3]u8 = undefined;
var packet_index: usize = 0;

pub fn mouseHandler(regs: *InterruptRegisters) void {
    _ = regs;
    const byte = Port.inb(data_port);

    if (packet_index == 0 and byte & 0x08 == 0) return;

    packet[packet_index] = byte;
    packet_index += 1;
    if (packet_index < packet.len) return;
    packet_index = 0;

    const delta_x: i8 = @bitCast(packet[1]);
    const delta_y: i8 = @bitCast(packet[2]);
    std.log.info("Mouse delta: x={d}, y={d}", .{ delta_x, delta_y });
}
