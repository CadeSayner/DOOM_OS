const std = @import("std");
const os = @import("doom_os");
const Surface = @import("root.zig").Surface;

pub const TopDownBmp32 = struct {
    width: usize,
    height: usize,
    pixels: []u8,

    pub fn surface(self: *TopDownBmp32, allocator: std.mem.Allocator) !Surface {
        return .{
            .height = self.height,
            .width = self.width,
            .pixels = try packBgraToArgbU32(allocator, self.pixels),
            .stride = self.width,
        };
    }

    pub fn deinit(self: *TopDownBmp32, allocator: std.mem.Allocator) void {
        allocator.free(self.pixels);
    }
    // The caller owns the pixels and must call deinit when the image goes out of scope or is freed
    pub fn loadTopDown32BitBmp(allocator: std.mem.Allocator, path: []const u8) !TopDownBmp32 {
        const fd = try os.open(path, 0);
        defer os.close(fd) catch {};

        var hdr: [54]u8 = undefined;
        const hdr_read = try os.readFull(fd, &hdr);

        if (hdr_read != hdr.len) {
            return error.InvalidBmpSignature;
        }

        if (!std.mem.eql(u8, hdr[0..2], "BM")) {
            return error.InvalidBmpSignature;
        }

        const pixel_offset = std.mem.readInt(u32, hdr[0x0A..][0..4], .little);
        const dib_size = std.mem.readInt(u32, hdr[0x0E..][0..4], .little);
        const raw_width = std.mem.readInt(i32, hdr[0x12..][0..4], .little);
        const raw_height = std.mem.readInt(i32, hdr[0x16..][0..4], .little);
        const bpp = std.mem.readInt(u16, hdr[0x1C..][0..2], .little);
        const compression = std.mem.readInt(u32, hdr[0x1E..][0..4], .little);

        std.log.info(
            "bmp header: pixel_offset={d} dib_size={d} raw_width={d} raw_height={d} bpp={d} compression={d}",
            .{ pixel_offset, dib_size, raw_width, raw_height, bpp, compression },
        );

        if (dib_size < 40 or raw_width <= 0 or raw_height >= 0 or bpp != 32 or compression != 0) {
            return error.UnsupportedBmpFormat;
        }

        const abs_height: u32 = @intCast(-@as(i64, raw_height));
        const width: usize = @intCast(raw_width);
        const height: usize = @intCast(abs_height);

        _ = try os.seek(fd, @intCast(pixel_offset), os.Whence.start);
        const pixel_bytes = try std.math.mul(usize, try std.math.mul(usize, width, height), 4);
        const pixels = try allocator.alloc(u8, pixel_bytes);
        errdefer allocator.free(pixels);

        // read into the pixel slice
        const read = try os.readFull(fd, pixels);
        if (read < pixels.len) {
            std.log.err("Failed to read entire image into memory!", .{});
            return error.ImageReadFailed;
        }

        return .{ .height = height, .width = width, .pixels = pixels };
    }

    pub fn packBgraToArgbU32(
        allocator: std.mem.Allocator,
        bgra_bytes: []const u8,
    ) ![]u32 {
        if (bgra_bytes.len % 4 != 0) {
            return error.InvalidPixelBufferLength;
        }

        const pixel_count = bgra_bytes.len / 4;
        const out = try allocator.alloc(u32, pixel_count);

        var i: usize = 0;
        while (i < pixel_count) : (i += 1) {
            const base = i * 4;
            const b: u32 = bgra_bytes[base + 0];
            const g: u32 = bgra_bytes[base + 1];
            const r: u32 = bgra_bytes[base + 2];
            const a: u32 = bgra_bytes[base + 3];

            out[i] = (a << 24) | (r << 16) | (g << 8) | b;
        }

        return out;
    }
};
