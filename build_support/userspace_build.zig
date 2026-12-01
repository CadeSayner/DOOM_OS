const std = @import("std");
const support = @import("build_support.zig");

pub fn build(b: *std.Build, user_target: std.Build.ResolvedTarget) std.Build.LazyPath {
    const user_optimize: std.builtin.OptimizeMode = .ReleaseFast;
    const gfxlib = b.addLibrary(.{
        .name = "gfxlib",
        .root_module = b.createModule(.{
            .root_source_file = b.path("userspace/gfxlib/root.zig"),
            .target = user_target,
            .optimize = user_optimize,
            .single_threaded = true,
            .stack_protector = false,
        }),
    });
    gfxlib.root_module.addImport("doom_os", createUserOsModule(b, user_target, user_optimize));
    b.installArtifact(gfxlib);
    const library_sources = b.run(&.{ "find", "userspace", "-mindepth", "2", "-maxdepth", "2", "-type", "f", "-name", "root.zig" });
    const wm_proto = if (hasSource(library_sources, "userspace/wm_proto/root.zig")) b.createModule(.{
        .root_source_file = b.path("userspace/wm_proto/root.zig"),
        .target = user_target,
        .optimize = user_optimize,
        .single_threaded = true,
        .stack_protector = false,
    }) else null;
    const wm_client = if (hasSource(library_sources, "userspace/wm_client/root.zig")) b.addLibrary(.{
        .name = "wm_client",
        .root_module = b.createModule(.{
            .root_source_file = b.path("userspace/wm_client/root.zig"),
            .target = user_target,
            .optimize = user_optimize,
            .single_threaded = true,
            .stack_protector = false,
        }),
    }) else null;
    if (wm_client) |client| {
        if (wm_proto) |proto| client.root_module.addImport("wm_proto", proto);
        client.root_module.addImport("doom_os", createUserOsModule(b, user_target, user_optimize));
        client.root_module.addImport("gfxlib", gfxlib.root_module);
        client.root_module.addIncludePath(b.path("userspace/libc/include"));
        client.root_module.addIncludePath(b.path("userspace/wm_proto/include"));
        client.root_module.addIncludePath(b.path("userspace/wm_client/include"));
        b.installArtifact(client);
    }
    for ([_][]const u8{ "userspace/libc/include", "userspace/wm_proto/include", "userspace/wm_client/include" }) |include_dir| {
        const headers = b.addInstallDirectory(.{
            .source_dir = b.path(include_dir),
            .install_dir = .header,
            .install_subdir = "",
            .include_extensions = &.{".h"},
        });
        b.getInstallStep().dependOn(&headers.step);
    }
    const libc = b.addLibrary(.{
        .name = "doomc",
        .root_module = b.createModule(.{
            .root_source_file = b.path("userspace/libc/libc.zig"),
            .target = user_target,
            .optimize = user_optimize,
            .single_threaded = true,
            .stack_protector = false,
        }),
    });
    b.installArtifact(libc);
    const crt0 = support.assembleWithNasm(b, "userspace/libc/crt0.s");
    const user_c_flags = &[_][]const u8{
        "-m32",         "-O2",      "-ffreestanding", "-nostdinc", "-fno-stack-protector",
        "-fno-builtin", "-fno-pic", "-fno-pie",       "-mno-sse",  "-mno-sse2",
        "-mno-mmx",
    };
    const doom_sources = &[_][]const u8{
        "dummy.c",    "am_map.c",     "doomdef.c",     "doomstat.c", "dstrings.c", "d_event.c",  "d_items.c",
        "d_iwad.c",   "d_loop.c",     "d_main.c",      "d_mode.c",   "d_net.c",    "f_finale.c", "f_wipe.c",
        "g_game.c",   "hu_lib.c",     "hu_stuff.c",    "info.c",     "i_cdmus.c",  "i_endoom.c", "i_joystick.c",
        "i_scale.c",  "i_sound.c",    "i_system.c",    "i_timer.c",  "memio.c",    "m_argv.c",   "m_bbox.c",
        "m_cheat.c",  "m_config.c",   "m_controls.c",  "m_fixed.c",  "m_menu.c",   "m_misc.c",   "m_random.c",
        "p_ceilng.c", "p_doors.c",    "p_enemy.c",     "p_floor.c",  "p_inter.c",  "p_lights.c", "p_map.c",
        "p_maputl.c", "p_mobj.c",     "p_plats.c",     "p_pspr.c",   "p_saveg.c",  "p_setup.c",  "p_sight.c",
        "p_spec.c",   "p_switch.c",   "p_telept.c",    "p_tick.c",   "p_user.c",   "r_bsp.c",    "r_data.c",
        "r_draw.c",   "r_main.c",     "r_plane.c",     "r_segs.c",   "r_sky.c",    "r_things.c", "sha1.c",
        "sounds.c",   "statdump.c",   "st_lib.c",      "st_stuff.c", "s_sound.c",  "tables.c",   "v_video.c",
        "wi_stuff.c", "w_checksum.c", "w_file.c",      "w_main.c",   "w_wad.c",    "z_zone.c",   "w_file_stdc.c",
        "i_input.c",  "i_video.c",    "doomgeneric.c",
    };
    var programs: std.ArrayList(UserProgram) = .empty;
    const doom_variants = [_]struct { name: []const u8, platform: []const u8 }{
        .{ .name = "doom", .platform = "userspace/doom/doomgeneric_c-os.c" },
        .{ .name = "doom-left", .platform = "userspace/doom/doomgeneric_c-os-left.c" },
        .{ .name = "doom-right", .platform = "userspace/doom/doomgeneric_c-os-right.c" },
    };
    for (doom_variants) |variant| {
        const doom = addUserProgram(b, variant.name, user_target, user_optimize, crt0, libc, null);
        doom.root_module.addCMacro("DOOMGENERIC_RGBA", "1");
        doom.root_module.addCSourceFiles(.{ .root = b.path("userspace/doom"), .files = doom_sources, .flags = user_c_flags });
        doom.root_module.addCSourceFile(.{ .file = b.path(variant.platform), .flags = user_c_flags });
        programs.append(b.allocator, .{ .exe = doom, .filename = b.fmt("{s}.elf", .{variant.name}) }) catch @panic("OOM");
    }
    const sources = b.run(&.{ "find", "userspace", "-mindepth", "2", "-maxdepth", "2", "-type", "f", "(", "-name", "main.zig", "-o", "-name", "main.c", ")" });
    var lines = std.mem.splitScalar(u8, sources, '\n');
    while (lines.next()) |source| {
        if (source.len == 0) continue;
        const directory = std.fs.path.dirname(source) orelse @panic("Invalid user program path");
        const name = std.fs.path.basename(directory);
        for (name) |c| {
            if (!std.ascii.isAlphanumeric(c) and c != '-' and c != '_')
                std.debug.panic("Invalid user program directory name: {s}", .{name});
        }
        const filename = b.fmt("{s}.elf", .{name});
        for (programs.items) |existing| {
            if (std.mem.eql(u8, existing.filename, filename))
                std.debug.panic("Duplicate user program: {s}", .{filename});
        }
        const is_zig = std.mem.endsWith(u8, source, ".zig");
        const user_exe = addUserProgram(b, name, user_target, user_optimize, crt0, libc, if (is_zig) source else null);
        user_exe.root_module.addIncludePath(b.path("userspace/wm_proto/include"));
        user_exe.root_module.addIncludePath(b.path("userspace/wm_client/include"));
        if (is_zig) {
            user_exe.root_module.addImport("gfxlib", gfxlib.root_module);
            if (wm_proto) |proto| user_exe.root_module.addImport("wm_proto", proto);
            if (wm_client) |client| user_exe.root_module.addImport("wm_client", client.root_module);
        } else {
            if (wm_client) |client| user_exe.root_module.linkLibrary(client);
            user_exe.root_module.addCSourceFile(.{ .file = b.path(source), .flags = user_c_flags });
        }
        programs.append(b.allocator, .{ .exe = user_exe, .filename = filename }) catch @panic("OOM");
    }
    std.mem.sort(UserProgram, programs.items, {}, struct {
        fn lessThan(_: void, a: UserProgram, c: UserProgram) bool {
            return std.mem.lessThan(u8, a.filename, c.filename);
        }
    }.lessThan);

    const wad = b.addSystemCommand(&.{ "tar", "-xOf" });
    wad.addFileArg(b.path("DOOMOS/boot/init_rd.tar"));
    wad.addArg("doom1.wad");
    const initrd_files = b.addWriteFiles();
    _ = initrd_files.addCopyFile(wad.captureStdOut(.{}), "doom1.wad");
    _ = initrd_files.addCopyFile(b.path("userspace/gfxlib/font8x8.bin"), "font8x8.bin");
    _ = initrd_files.addCopyFile(b.path("userspace/gfxlib/terminal8x16.bin"), "terminal8x16.bin");
    _ = initrd_files.addCopyFile(b.path("userspace/gfxlib/terminal-font.OFL.txt"), "terminal-font.OFL.txt");
    const make_initrd = b.addSystemCommand(&.{ "tar", "-cf" });
    const initrd = make_initrd.addOutputFileArg("init_rd.tar");
    make_initrd.addArg("-C");
    make_initrd.addDirectoryArg(initrd_files.getDirectory());
    for (programs.items) |entry| {
        _ = initrd_files.addCopyFile(entry.exe.getEmittedBin(), entry.filename);
        make_initrd.addArg(entry.filename);
        b.getInstallStep().dependOn(&b.addInstallFileWithDir(entry.exe.getEmittedBin(), .bin, entry.filename).step);
    }
    make_initrd.addArg("doom1.wad");
    make_initrd.addArg("font8x8.bin");
    make_initrd.addArg("terminal8x16.bin");
    make_initrd.addArg("terminal-font.OFL.txt");
    b.getInstallStep().dependOn(&b.addInstallFileWithDir(initrd, .bin, "init_rd.tar").step);

    return initrd;
}

fn hasSource(sources: []const u8, path: []const u8) bool {
    var lines = std.mem.splitScalar(u8, sources, '\n');
    while (lines.next()) |line| {
        if (std.mem.eql(u8, line, path)) return true;
    }
    return false;
}

const UserProgram = struct {
    exe: *std.Build.Step.Compile,
    filename: []const u8,
};

fn addUserProgram(
    b: *std.Build,
    name: []const u8,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    crt0: std.Build.LazyPath,
    libc: *std.Build.Step.Compile,
    zig_source: ?[]const u8,
) *std.Build.Step.Compile {
    const module = b.createModule(.{
        .root_source_file = if (zig_source) |path| b.path(path) else null,
        .target = target,
        .optimize = optimize,
        .single_threaded = true,
        .stack_protector = false,
    });
    module.addIncludePath(b.path("userspace/libc/include"));
    module.addObjectFile(crt0);
    module.linkLibrary(libc);
    if (zig_source != null) {
        module.addImport("doom_os", createUserOsModule(b, target, optimize));
    }
    const result = b.addExecutable(.{ .name = name, .root_module = module });
    result.entry = .{ .symbol_name = "_start" };
    return result;
}

fn createUserOsModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    return b.createModule(.{
        .root_source_file = b.path("userspace/zig/os.zig"),
        .target = target,
        .optimize = optimize,
        .single_threaded = true,
    });
}
