//! Minimal PNG writer for kairo screenshot: 8-bit RGB, one zlib-compressed
//! IDAT, no ancillary chunks. Pure Zig (std.compress.zlib), unit-tested.

const std = @import("std");

const signature = [_]u8{ 0x89, 'P', 'N', 'G', '\r', '\n', 0x1A, '\n' };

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
