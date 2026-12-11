//! Minimal PNG writer for kairo screenshot: 8-bit RGB, one zlib-compressed
//! IDAT, no ancillary chunks. Pure Zig (std.compress.zlib), unit-tested.
//!
//! It also converts the packed 32-bit buffers that wlr-screencopy hands back
//! into RGB, because the format the compositor picks is not always XRGB8888.

const std = @import("std");

const signature = [_]u8{ 0x89, 'P', 'N', 'G', '\r', '\n', 0x1A, '\n' };

/// Packed formats a screencopy frame can advertise. The `wl_shm` numbers are
/// protocol constants, so they are repeated here rather than pulled from a C
/// header: the core must stay buildable with no Wayland dependency.
pub const PackedFormat = enum {
    argb8888,
    xrgb8888,
    abgr8888,
    xbgr8888,
};

pub const shm_argb8888: u32 = 0;
pub const shm_xrgb8888: u32 = 1;
pub const shm_abgr8888: u32 = 0x34324241;
pub const shm_xbgr8888: u32 = 0x34324258;

pub fn packedFormat(value: u32) ?PackedFormat {
    return switch (value) {
        shm_argb8888 => .argb8888,
        shm_xrgb8888 => .xrgb8888,
        shm_abgr8888 => .abgr8888,
        shm_xbgr8888 => .xbgr8888,
        else => null,
    };
}

pub fn packedShmFormat(format: PackedFormat) u32 {
    return switch (format) {
        .argb8888 => shm_argb8888,
        .xrgb8888 => shm_xrgb8888,
        .abgr8888 => shm_abgr8888,
        .xbgr8888 => shm_xbgr8888,
    };
}

/// Converts a packed 32-bit buffer (stride bytes per row, rows top-down unless
/// `y_invert`) into top-down RGB, 3 bytes per pixel.
///
/// ARGB/XRGB store bytes B,G,R,(A); ABGR/XBGR store R,G,B,(A). Assuming the
/// former for the latter is what rotates the channels in captures from
/// GLES2/DRM outputs.
pub fn packedToRgb(
    alloc: std.mem.Allocator,
    width: u32,
    height: u32,
    stride: u32,
    format: PackedFormat,
    y_invert: bool,
    map: []const u8,
) ![]u8 {
    if (width == 0 or height == 0) return error.EmptyImage;
    if (@as(usize, stride) < @as(usize, width) * 4) return error.SizeMismatch;
    if (map.len < @as(usize, stride) * @as(usize, height)) return error.SizeMismatch;

    const rgb = try alloc.alloc(u8, @as(usize, width) * @as(usize, height) * 3);
    errdefer alloc.free(rgb);
    const swap = format == .argb8888 or format == .xrgb8888;
    var y: u32 = 0;
    while (y < height) : (y += 1) {
        const src_row: u32 = if (y_invert) height - 1 - y else y;
        const src = map[@as(usize, src_row) * @as(usize, stride) ..];
        const dst = rgb[@as(usize, y) * width * 3 ..][0 .. width * 3];
        for (0..width) |x| {
            const px = src[x * 4 ..][0..4];
            if (swap) {
                dst[x * 3 + 0] = px[2]; // R
                dst[x * 3 + 1] = px[1]; // G
                dst[x * 3 + 2] = px[0]; // B
            } else {
                dst[x * 3 + 0] = px[0]; // R
                dst[x * 3 + 1] = px[1]; // G
                dst[x * 3 + 2] = px[2]; // B
            }
        }
    }
    return rgb;
}

test "packed formats round-trip through their wl_shm numbers" {
    try std.testing.expectEqual(@as(?PackedFormat, .argb8888), packedFormat(0));
    try std.testing.expectEqual(@as(?PackedFormat, .xrgb8888), packedFormat(1));
    try std.testing.expectEqual(@as(?PackedFormat, .abgr8888), packedFormat(0x34324241));
    try std.testing.expectEqual(@as(?PackedFormat, .xbgr8888), packedFormat(0x34324258));
    try std.testing.expectEqual(@as(?PackedFormat, null), packedFormat(0x36314752));
    for (std.enums.values(PackedFormat)) |format| {
        try std.testing.expectEqual(format, packedFormat(packedShmFormat(format)).?);
    }
}

test "packedToRgb honours channel order and y-inversion" {
    const testing = std.testing;
    // XRGB8888 in memory is B,G,R,X on little-endian.
    const xrgb = [_]u8{ 0xa5, 0x6e, 0x3a, 0xff, 0x00, 0x00, 0xff, 0xff };
    const a = try packedToRgb(testing.allocator, 2, 1, 8, .xrgb8888, false, &xrgb);
    defer testing.allocator.free(a);
    try testing.expectEqualSlices(u8, &.{ 0x3a, 0x6e, 0xa5, 0xff, 0x00, 0x00 }, a);

    // ABGR8888 stores the same two pixels as R,G,B,A.
    const abgr = [_]u8{ 0x3a, 0x6e, 0xa5, 0xff, 0xff, 0x00, 0x00, 0xff };
    const b = try packedToRgb(testing.allocator, 2, 1, 8, .abgr8888, false, &abgr);
    defer testing.allocator.free(b);
    try testing.expectEqualSlices(u8, a, b);

    // ARGB8888 has the same byte layout as XRGB8888.
    const c1 = try packedToRgb(testing.allocator, 2, 1, 8, .argb8888, false, &xrgb);
    defer testing.allocator.free(c1);
    try testing.expectEqualSlices(u8, a, c1);
    // XBGR8888 has the same byte layout as ABGR8888.
    const c2 = try packedToRgb(testing.allocator, 2, 1, 8, .xbgr8888, false, &abgr);
    defer testing.allocator.free(c2);
    try testing.expectEqualSlices(u8, a, c2);

    // y_invert flips rows, not channels.
    const rows = [_]u8{ 0x00, 0x00, 0xff, 0xff, 0xa5, 0x6e, 0x3a, 0xff };
    const e = try packedToRgb(testing.allocator, 1, 2, 4, .xrgb8888, true, &rows);
    defer testing.allocator.free(e);
    try testing.expectEqualSlices(u8, &.{ 0x3a, 0x6e, 0xa5, 0xff, 0x00, 0x00 }, e);
}

test "packedToRgb rejects buffers too small for the declared size" {
    const testing = std.testing;
    try testing.expectError(error.EmptyImage, packedToRgb(testing.allocator, 0, 4, 4, .xrgb8888, false, &.{}));
    try testing.expectError(error.SizeMismatch, packedToRgb(testing.allocator, 4, 4, 8, .xrgb8888, false, &.{0} ** 128));
    try testing.expectError(error.SizeMismatch, packedToRgb(testing.allocator, 4, 4, 16, .xrgb8888, false, &.{0} ** 16));
}

fn chunk(out: *std.ArrayList(u8), kind: *const [4]u8, data: []const u8) !void {
    var len_bytes: [4]u8 = undefined;
    std.mem.writeInt(u32, &len_bytes, @intCast(data.len), .big);
    try out.appendSlice(&len_bytes);
    try out.appendSlice(kind);
    try out.appendSlice(data);
    var crc = std.hash.Crc32.init();
    crc.update(kind);
    crc.update(data);
    var crc_bytes: [4]u8 = undefined;
    std.mem.writeInt(u32, &crc_bytes, crc.final(), .big);
    try out.appendSlice(&crc_bytes);
}

/// Encodes `rgb` (3 bytes per pixel, row-major, top-left first) as a PNG.
pub fn encodeRgb(alloc: std.mem.Allocator, rgb: []const u8, width: u32, height: u32) ![]u8 {
    if (width == 0 or height == 0) return error.EmptyImage;
    if (rgb.len != @as(usize, width) * height * 3) return error.SizeMismatch;

    var out = std.ArrayList(u8).init(alloc);
    errdefer out.deinit();
    try out.appendSlice(&signature);

    var ihdr: [13]u8 = undefined;
    std.mem.writeInt(u32, ihdr[0..4], width, .big);
    std.mem.writeInt(u32, ihdr[4..8], height, .big);
    ihdr[8] = 8; // bit depth
    ihdr[9] = 2; // colour type: truecolour RGB
    ihdr[10] = 0; // compression
    ihdr[11] = 0; // filter
    ihdr[12] = 0; // interlace
    try chunk(&out, "IHDR", &ihdr);

    // Raw scanlines: each row prefixed with filter type 0 (none).
    var raw = std.ArrayList(u8).init(alloc);
    defer raw.deinit();
    const stride = @as(usize, width) * 3;
    var y: u32 = 0;
    while (y < height) : (y += 1) {
        try raw.append(0);
        try raw.appendSlice(rgb[y * stride .. (y + 1) * stride]);
    }

    var idat = std.ArrayList(u8).init(alloc);
    defer idat.deinit();
    var input = std.io.fixedBufferStream(raw.items);
    try std.compress.zlib.compress(input.reader(), idat.writer(), .{ .level = .default });
    try chunk(&out, "IDAT", idat.items);

    try chunk(&out, "IEND", &.{});
    return out.toOwnedSlice();
}

test "png round-trips through std's zlib decoder" {
    const testing = std.testing;
    const width = 3;
    const height = 2;
    // Deliberately asymmetric so byte order mistakes show up.
    const rgb = [_]u8{
        0xff, 0x00, 0x00, 0x00, 0xff, 0x00, 0x00, 0x00, 0xff,
        0x10, 0x20, 0x30, 0x40, 0x50, 0x60, 0x70, 0x80, 0x90,
    };
    const png = try encodeRgb(testing.allocator, &rgb, width, height);
    defer testing.allocator.free(png);

    try testing.expectEqualSlices(u8, &signature, png[0..8]);
    // IHDR width/height are big-endian at bytes 16..24.
    try testing.expectEqual(@as(u32, width), std.mem.readInt(u32, png[16..20], .big));
    try testing.expectEqual(@as(u32, height), std.mem.readInt(u32, png[20..24], .big));

    // Find IDAT and inflate it; expect filter byte + row bytes per row.
    var idat: []const u8 = &.{};
    var offset: usize = 8;
    while (offset < png.len) {
        const len = std.mem.readInt(u32, png[offset..][0..4], .big);
        const kind = png[offset + 4 ..][0..4];
        if (std.mem.eql(u8, kind, "IDAT")) idat = png[offset + 8 ..][0..len];
        offset += 12 + len;
    }
    try testing.expect(idat.len > 0);
    const stride = @as(usize, width) * 3;

    var compressed = std.io.fixedBufferStream(idat);
    var decompressed = std.ArrayList(u8).init(testing.allocator);
    defer decompressed.deinit();
    try std.compress.zlib.decompress(compressed.reader(), decompressed.writer());
    try testing.expectEqual(@as(usize, height * (1 + stride)), decompressed.items.len);
    var row: usize = 0;
    while (row < height) : (row += 1) {
        const base = row * (1 + stride);
        try testing.expectEqual(@as(u8, 0), decompressed.items[base]); // filter none
        try testing.expectEqualSlices(
            u8,
            rgb[row * stride .. (row + 1) * stride],
            decompressed.items[base + 1 .. base + 1 + stride],
        );
    }
}

test "png rejects bad dimensions" {
    try std.testing.expectError(error.EmptyImage, encodeRgb(std.testing.allocator, &.{}, 0, 0));
    try std.testing.expectError(error.SizeMismatch, encodeRgb(std.testing.allocator, &.{ 1, 2, 3 }, 2, 2));
}
