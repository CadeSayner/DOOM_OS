const os = @import("doom_os");
const std = @import("std");
const gfx = @import("gfxlib");
const Surface = gfx.Surface;
const Color = gfx.Color;
const Rect = gfx.Rect;
const Bmp32Bit = gfx.TopDownBmp32;
const Image = gfx.Image;

pub const std_options: std.Options = .{
    .log_level = .debug,
    .logFn = os.logFn,
};

const log = std.log.scoped(.gfx_test);

const palette = struct {
    const void_indigo: Color = gfx.colors.rgbToU32(13, 17, 23);
    const mint_slate: Color = gfx.colors.rgbToU32(30, 41, 59);
    const cyber_cyan: Color = gfx.colors.rgbToU32(0, 245, 212);
    const electric_magenta: Color = gfx.colors.rgbToU32(255, 42, 133);
    const solar_amber: Color = gfx.colors.rgbToU32(255, 183, 3);
    const ultraviolet: Color = gfx.colors.rgbToU32(123, 44, 191);
};

fn drawTestPattern(surf: *Surface) void {
    surf.clear(palette.void_indigo);

    // 1. Checkerboard tiles (catches stride/pitch bugs immediately)
    const tile: i32 = 32;
    const w: i32 = @intCast(surf.width);
    const h: i32 = @intCast(surf.height);

    var y: i32 = 0;
    while (y < h) : (y += tile) {
        var x: i32 = 0;
        while (x < w) : (x += tile) {
            const tx = @divFloor(x, tile);
            const ty = @divFloor(y, tile);
            if (@mod(tx + ty, 2) == 0) {
                surf.fillRect(.{ .x = x, .y = y, .w = tile, .h = tile }, palette.mint_slate);
            }
        }
    }

    // 2. Layered accent blocks + crisp border
    surf.fillRect(.{ .x = 80, .y = 80, .w = 240, .h = 140 }, palette.ultraviolet);
    surf.drawRect(.{ .x = 80, .y = 80, .w = 240, .h = 140 }, 3, palette.cyber_cyan);

    surf.fillRect(.{ .x = 200, .y = 150, .w = 220, .h = 120 }, palette.electric_magenta);
    surf.drawRect(.{ .x = 200, .y = 150, .w = 220, .h = 120 }, 3, palette.solar_amber);

    // 3. Outer screen frame (tests right/bottom edge clipping)
    surf.drawRect(.{ .x = 8, .y = 8, .w = w - 16, .h = h - 16 }, 4, palette.cyber_cyan);
}

fn reportError(err: anyerror) void {
    log.err("Error: {s}", .{@errorName(err)});
}

fn run() !void {
    const buffer = try os.mapLinearFramebuffer();
    const fb_info = try os.framebufferInfo();

    var image = try Image.load(os.allocator, "output_topdown.bmp");
    const image_surface = try image.surface(os.allocator);

    var main_surface: Surface = .{
        .height = fb_info.height,
        .width = fb_info.width,
        .pixels = buffer,
        .stride = fb_info.pitch_bytes / 4,
    };

    drawTestPattern(&main_surface);

    const font = gfx.Font.init(.terminal8x16);
    main_surface.drawText(&font, 96, 100, "DOOM OS  |  8x16 BITMAP FONT", palette.cyber_cyan, null);
    main_surface.drawText(&font, 96, 120, "Hello from userspace!", palette.solar_amber, null);
    log.info("Initialized font and drew text.", .{});

    main_surface.blit(400, 100, &image_surface, null);
}

export fn main() c_int {
    run() catch |err| {
        reportError(err);
        return 1;
    };
    return 0;
}
