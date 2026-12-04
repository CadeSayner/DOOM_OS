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
const max_vmmouse_packets: usize = 255;
const vmware_port: u16 = 0x5658;
const vmware_magic: u32 = 0x564D5868;
const vm_cmd_data: u32 = 39;
const vm_cmd_status: u32 = 40;
const vm_cmd_command: u32 = 41;
const vm_enable: u32 = 0x45414552;
const vm_disable: u32 = 0x000000F5;
const vm_request_absolute: u32 = 0x53424152;
const vm_version_id: u32 = 0x3442554A;
const vm_relative_packet: u32 = 0x00010000;

var packet: [3]u8 = undefined;
var packet_index: usize = 0;
var vmmouse_active = false;

pub const MouseEvent = extern struct {
    dx: i16 align(1),
    dy: i16 align(1),
    x: u16 align(1),
    y: u16 align(1),
    left: bool,
    right: bool,
    middle: bool,
    absolute: bool,
};

const BackdoorResult = struct {
    eax: u32,
    ebx: u32,
    ecx: u32,
    edx: u32,
};

fn backdoor(command: u32, argument: u32) BackdoorResult {
    var eax: u32 = undefined;
    var ebx: u32 = undefined;
    var ecx: u32 = undefined;
    var edx: u32 = undefined;
    asm volatile ("inl %[port], %[eax]"
        : [eax] "={eax}" (eax),
          [ebx] "={ebx}" (ebx),
          [ecx] "={ecx}" (ecx),
          [edx] "={edx}" (edx),
        : [magic] "{eax}" (vmware_magic),
          [argument] "{ebx}" (argument),
          [command] "{ecx}" (command),
          [port] "{dx}" (vmware_port),
        : .{ .memory = true });
    return .{ .eax = eax, .ebx = ebx, .ecx = ecx, .edx = edx };
}

fn enableVmmouse() bool {
    _ = backdoor(vm_cmd_command, vm_enable);
    const status = backdoor(vm_cmd_status, 0).eax;
    if ((status & 0xFFFF0000) == 0xFFFF0000 or (status & 0xFFFF) == 0) return false;

    if (backdoor(vm_cmd_data, 1).eax != vm_version_id) {
        _ = backdoor(vm_cmd_command, vm_disable);
        return false;
    }

    _ = backdoor(vm_cmd_command, vm_request_absolute);
    return true;
}

fn pollVmmouse() void {
    for (0..max_vmmouse_packets) |_| {
        const status = backdoor(vm_cmd_status, 0).eax;
        if ((status & 0xFFFF0000) == 0xFFFF0000) return;

        const queue_length = status & 0xFFFF;
        if (queue_length < 4 or queue_length % 4 != 0) return;

        const data = backdoor(vm_cmd_data, 4);
        const relative = data.eax & vm_relative_packet != 0;
        const dx: i16 = if (relative) @truncate(@as(i32, @bitCast(data.ebx))) else 0;
        const dy: i16 = if (relative) @truncate(0 -% @as(i32, @bitCast(data.ecx))) else 0;
        emit(MouseEvent{
            .dx = dx,
            .dy = dy,
            .x = if (relative) 0 else @truncate(data.ebx),
            .y = if (relative) 0 else @truncate(data.ecx),
            .left = data.eax & 0x20 != 0,
            .right = data.eax & 0x10 != 0,
            .middle = data.eax & 0x08 != 0,
            .absolute = !relative,
        });
    }
}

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

    emit(MouseEvent{
        .dx = dx,
        .dy = dy,
        .x = 0,
        .y = 0,
        .left = left,
        .right = right,
        .middle = middle,
        .absolute = false,
    });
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
    vmmouse_active = enableVmmouse();
    std.log.info("VMMouse absolute input: {}", .{vmmouse_active});
    std.log.info("PS/2 mouse initialized", .{});
}

pub fn mouseHandler(regs: *InterruptRegisters) void {
    _ = regs;
    for (0..max_irq_bytes) |_| {
        const status = Port.inb(command_port);
        if (status & status_output_full == 0) break;

        const byte = Port.inb(data_port);
        if (!vmmouse_active and status & status_auxiliary != 0) processMouseByte(byte);
    }
    if (vmmouse_active) pollVmmouse();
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
