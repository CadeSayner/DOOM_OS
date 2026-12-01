const std = @import("std");
const support = @import("build_support.zig");

pub fn build(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, program: []const u8) *std.Build.Step.Compile {
    const exe = b.addExecutable(.{
        .name = "kernel.bin",
        .root_module = b.createModule(.{
            .target = target,
            .optimize = optimize,
        }),
    });

    exe.setLinkerScript(b.path("linker.ld"));
    exe.entry = .disabled;
    exe.root_module.addIncludePath(b.path("include"));

    const c_flags = &[_][]const u8{
        "-g",
        "-m32",
        "-ffreestanding",
        "-fno-stack-protector",
        "-fno-builtin",
        "-fno-pic",
        "-fno-pie",
        "-mno-sse",
        "-mno-sse2",
        "-mno-mmx",
    };

    var boot_asm_path: ?[]const u8 = null;
    const boot_marker = "arch" ++ std.fs.path.sep_str ++ "x86" ++ std.fs.path.sep_str ++ "boot.s";

    const collect = struct {
        fn run(bb: *std.Build, pattern: []const u8) std.ArrayList([]const u8) {
            var list: std.ArrayList([]const u8) = .empty;
            const output = bb.run(&[_][]const u8{ "find", "kernel", "-name", pattern });
            var lines = std.mem.splitScalar(u8, output, '\n');
            while (lines.next()) |line| {
                const trimmed = std.mem.trim(u8, line, " \t\r\n");
                if (trimmed.len == 0) continue;
                list.append(bb.allocator, trimmed) catch @panic("OOM");
            }
            return list;
        }
    }.run;

    const c_files = collect(b, "*.c");
    const asm_files_all = collect(b, "*.s");

    var asm_files: std.ArrayList([]const u8) = .empty;
    for (asm_files_all.items) |path| {
        if (std.mem.endsWith(u8, path, boot_marker)) {
            boot_asm_path = path;
        } else {
            asm_files.append(b.allocator, path) catch @panic("OOM");
        }
    }

    // Keep the boot object first in link order.
    if (boot_asm_path) |bp| {
        exe.root_module.addObjectFile(support.assembleWithNasm(b, bp));
    } else {
        std.debug.print(
            "warning: kernel/arch/x86/boot.s not found; boot object will not be forced first in link order\n",
            .{},
        );
    }

    for (asm_files.items) |path| {
        exe.root_module.addObjectFile(support.assembleWithNasm(b, path));
    }

    if (c_files.items.len > 0) {
        exe.root_module.addCSourceFiles(.{
            .root = b.path("."),
            .files = c_files.items,
            .flags = c_flags,
        });
    }

    const zig_obj = b.addObject(.{
        .name = "kernel_zig",
        .root_module = b.createModule(.{
            .root_source_file = b.path("kernel/kernel.zig"),
            .target = target,
            .optimize = optimize,
            .single_threaded = true,
            .stack_protector = false,
        }),
    });
    const options = b.addOptions();
    options.addOption([]const u8, "program", program);
    zig_obj.root_module.addOptions("build_options", options);

    exe.root_module.addObject(zig_obj);

    b.installArtifact(exe);

    return exe;
}
