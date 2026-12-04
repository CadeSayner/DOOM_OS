const std = @import("std");
const Port = @import("port.zig");
const InterruptRegisters = @import("../arch/x86/idt.zig").InterruptRegisters;
const CharacterDevice = @import("../fs/vfs/character_device.zig").CharacterDevice;
const Ps2Mouse = @import("ps2_mouse.zig");
const command_port: u16 = 0x64;
const data_port: u16 = 0x60;
const status_output_full: u8 = 0x01;
const status_input_full: u8 = 0x02;
const status_auxiliary: u8 = 0x20;
const max_wait: usize = 100_000;
const max_irq_bytes: usize = 16;

var packet: [3]u8 = undefined;
var packet_index: usize = 0;

pub const MouseEvent = extern struct {
    dx: i16 align(1),
    dy: i16 align(1),
    left: bool,
    right: bool,
    middle: bool,
};

fn processMouseByte(byte: u8) void {
    if (packet_index == 0 and byte & 0x08 == 0) return; // resync

    packet[packet_index] = byte;
    packet_index += 1;
    if (packet_index < packet.len) return;
    packet_index = 0;

    const flags = packet[0];
    if (flags & 0xC0 != 0) return; // x/y overflow, discard

    var dx: i16 = packet[1];
    var dy: i16 = packet[2];
    if (flags & 0x10 != 0) dx -= 256; // x sign bit
    if (flags & 0x20 != 0) dy -= 256; // y sign bit
    dy = -dy; // screen coordinates: down is positive

    const left = flags & 0x01 != 0;
    const right = flags & 0x02 != 0;
    const middle = flags & 0x04 != 0;

    std.log.info("Mouse: dx={d} dy={d} L={} R={} M={}", .{ dx, dy, left, right, middle });

    emit(MouseEvent{ .dx = dx, .dy = dy, .left = left, .right = right, .middle = middle });
}

fn waitForInputBufferEmpty() !void {
    for (0..max_wait) |_| {
        if (Port.inb(command_port) & status_input_full == 0) return;
    }
    return error.ControllerTimeout;
}

fn waitForOutputBufferFull() !void {
    for (0..max_wait) |_| {
        if (Port.inb(command_port) & status_output_full != 0) return;
    }
    return error.ControllerTimeout;
}

fn sendMouseCommand(command: u8) !void {
    try waitForInputBufferEmpty();
    Port.outb(command_port, 0xD4);
    try waitForInputBufferEmpty();
    Port.outb(data_port, command);
    try waitForOutputBufferFull();
    if (Port.inb(data_port) != 0xFA) return error.MouseCommandFailed;
}

pub fn init() !void {
    try waitForInputBufferEmpty();
    Port.outb(command_port, 0xA8);

    try waitForInputBufferEmpty();
    Port.outb(command_port, 0x20);
    try waitForOutputBufferFull();
    var config = Port.inb(data_port);
    config = (config | 0x02) & ~status_auxiliary;

    try waitForInputBufferEmpty();
    Port.outb(command_port, 0x60);
    try waitForInputBufferEmpty();
    Port.outb(data_port, config);

    try sendMouseCommand(0xF6);
    try sendMouseCommand(0xF4);
    std.log.info("PS/2 mouse initialized", .{});
}

pub fn mouseHandler(regs: *InterruptRegisters) void {
    _ = regs;
    for (0..max_irq_bytes) |_| {
        const status = Port.inb(command_port);
        if (status & status_output_full == 0) return;

        const byte = Port.inb(data_port);
        if (status & status_auxiliary != 0) processMouseByte(byte);
    }
}

const max_listeners = 1024;
pub const Listener = *CharacterDevice(Ps2Mouse.MouseEvent);

var listeners: [max_listeners]?Listener = .{null} ** max_listeners;
var listener_count: usize = 0;

pub fn subscribe(listener: Listener) !void {
    for (listeners[0..listener_count]) |existing| {
        if (existing == listener) return; // already subscribed
    }
    if (listener_count >= max_listeners) {
        return error.TooManyListeners;
    }
    listeners[listener_count] = listener;
    listener_count += 1;
}

pub fn emit(event: MouseEvent) void {
    for (listeners[0..listener_count]) |maybe_cd| {
        if (maybe_cd) |cd| {
            cd.push(event);
        }
    }
}
