const std = @import("std");

pub fn build(b: *std.Build) void {
    const optimize = b.standardOptimizeOption(.{});
    const program = b.option([]const u8, "program", "Executable name for kernel build options (default: doom.elf)") orelse "doom.elf";

    // 32-bit freestanding x86, no libc/OS — the Zig equivalent of `-m32`
    // plus a bare-metal target.
    const Feature = std.Target.x86.Feature;

    var disabled = std.Target.Cpu.Feature.Set.empty;
    disabled.addFeature(@intFromEnum(Feature.mmx));
    disabled.addFeature(@intFromEnum(Feature.sse));
    disabled.addFeature(@intFromEnum(Feature.sse2));
    disabled.addFeature(@intFromEnum(Feature.avx));
    disabled.addFeature(@intFromEnum(Feature.avx2));

    var enabled = std.Target.Cpu.Feature.Set.empty;
    enabled.addFeature(@intFromEnum(Feature.soft_float));

    const target = b.resolveTargetQuery(.{
        .cpu_arch = .x86,
        .os_tag = .freestanding,
        .abi = .none,
        .cpu_features_sub = disabled,
        .cpu_features_add = enabled,
    });

    const exe = @import("build_support/kernel_build.zig").build(b, target, optimize, program);

    const user_target = b.resolveTargetQuery(.{
        .cpu_arch = .x86,
        .os_tag = .freestanding,
        .abi = .none,
        .cpu_features_sub = disabled,
    });
    const filesystem_files = @import("build_support/userspace_build.zig").build(b, user_target);

    // ── run / debug / clean ────────────────────────────────────────────
    const build_root = b.build_root.path orelse ".";
    const disk_image = b.pathJoin(&.{ build_root, "drive.img" });
    const iso_files = b.addWriteFiles();
    _ = iso_files.addCopyFile(exe.getEmittedBin(), "boot/kernel");
    _ = iso_files.addCopyFile(b.path("DOOMOS/boot/grub/grub.cfg"), "boot/grub/grub.cfg");
    const make_iso = b.addSystemCommand(&[_][]const u8{"grub-mkrescue"});
    make_iso.addArg("-o");
    make_iso.addArg(b.pathJoin(&[_][]const u8{ build_root, "DOOMOS.iso" }));
    make_iso.addDirectoryArg(iso_files.getDirectory());
    const iso_step = b.step("iso", "Build the bootable ISO without starting QEMU");
    iso_step.dependOn(&make_iso.step);
    make_iso.step.dependOn(b.getInstallStep());

    const mkfs_script = b.path("kernel/fs/obese64fs/mkfs.py");
    const create_disk = b.addSystemCommand(&.{"python3"});
    create_disk.addFileArg(mkfs_script);
    create_disk.addDirectoryArg(filesystem_files);
    create_disk.addArg(disk_image);
    const mkdrive_step = b.step("mkdrive", "Recreate drive.img from current userland files (overwrites it)");
    mkdrive_step.dependOn(&create_disk.step);

    const ensure_disk = b.addSystemCommand(&.{
        "sh",
        "-c",
        "test -e \"$1\" || python3 \"$2\" \"$3\" \"$1\"",
        "ensure-disk",
        disk_image,
    });
    ensure_disk.addFileArg(mkfs_script);
    ensure_disk.addDirectoryArg(filesystem_files);

    const use_kvm = b.option(bool, "kvm", "Use KVM acceleration for QEMU") orelse canAccessKvm(b);
    const run_qemu = b.addSystemCommand(&[_][]const u8{"qemu-system-i386"});
    run_qemu.addArg("-cdrom");
    run_qemu.addArg(b.pathJoin(&[_][]const u8{ build_root, "DOOMOS.iso" }));
    run_qemu.addArgs(&.{ "-drive", b.fmt("file={s},format=raw,if=ide,index=0", .{disk_image}) });
    if (use_kvm) run_qemu.addArgs(&.{ "-accel", "kvm", "-cpu", "host" });
    run_qemu.addArgs(&[_][]const u8{
        "-m",       "896M",
        "-boot",    "d",
        "-serial",  "stdio",
        "-display", "gtk,show-cursor=off",
        "-monitor", "telnet:127.0.0.1:5555,server,nowait",
    });
    run_qemu.step.dependOn(&ensure_disk.step);
    run_qemu.step.dependOn(&make_iso.step);

    const run_step = b.step("run", "Build kernel, make ISO, boot in QEMU");
    run_step.dependOn(&run_qemu.step);

    const debug_qemu = b.addSystemCommand(&[_][]const u8{"qemu-system-i386"});
    debug_qemu.addArg("-cdrom");
    debug_qemu.addArg(b.pathJoin(&[_][]const u8{ build_root, "DOOMOS.iso" }));
    debug_qemu.addArgs(&.{ "-drive", b.fmt("file={s},format=raw,if=ide,index=0", .{disk_image}) });
    debug_qemu.addArgs(&[_][]const u8{
        "-m",         "896M",
        "-boot",      "d",
        "-d",         "int,cpu_reset",
        "-no-reboot", "-no-shutdown",
        "-s",         "-S",
    });
    debug_qemu.step.dependOn(&ensure_disk.step);
    debug_qemu.step.dependOn(&make_iso.step);

    const debug_step = b.step("debug", "Build kernel, make ISO, boot in QEMU paused for GDB");
    debug_step.dependOn(&debug_qemu.step);

    const clean_cmd = b.addSystemCommand(&[_][]const u8{
        "rm",                                                   "-rf", "zig-out", ".zig-cache", "zig-cache",
        b.pathJoin(&[_][]const u8{ build_root, "DOOMOS.iso" }),
    });
    const clean_step = b.step("clean", "Remove build artifacts");
    clean_step.dependOn(&clean_cmd.step);
}

fn canAccessKvm(b: *std.Build) bool {
    const file = std.Io.Dir.openFileAbsolute(b.graph.io, "/dev/kvm", .{ .mode = .read_write }) catch return false;
    file.close(b.graph.io);
    return true;
}
