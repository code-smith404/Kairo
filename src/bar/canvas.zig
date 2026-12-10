//! Pixel canvas for kairo-bar: an ARGB view over an shm buffer plus 5x7
//! bitmap-font text drawing. Pure logic, unit-tested without Wayland.

const std = @import("std");
const font = @import("font.zig");

/// Pixel value in wl_shm XRGB8888 layout: 0x00RRGGBB (alpha ignored).
pub const Color = u32;

pub fn hexColor(hex: []const u8, fallback: Color) Color {
    if (hex.len != 7 or hex[0] != '#') return fallback;
    const value = std.fmt.parseInt(u32, hex[1..7], 16) catch return fallback;
    return value & 0xffffff;
}

pub const Canvas = struct {
    width: u32,
    height: u32,
    pixels: []u32,

    pub fn init(width: u32, height: u32, pixels: []u32) Canvas {
        return .{ .width = width, .height = height, .pixels = pixels };
    }

    pub fn fill(self: *const Canvas, color: Color) void {
        @memset(self.pixels, color);
    }

    fn set(self: *const Canvas, x: u32, y: u32, color: Color) void {
        if (x >= self.width or y >= self.height) return;
        self.pixels[y * self.width + x] = color;
    }

    /// Draws `text` with its top-left glyph cell at (x, y). Clips silently.
    /// Glyph rows are bit strings with the high bit (bit 4) as the leftmost
    /// column, so `0b10000` lights the left column.
    pub fn text(self: *const Canvas, str: []const u8, x: i32, y: i32, color: Color, scale: u32) void {
        var cursor = x;
        for (str) |byte| {
            const glyph = font.glyph(byte);
            var row: u32 = 0;
            while (row < font.glyph_height) : (row += 1) {
                const bits = glyph[row];
                var col: u32 = 0;
                while (col < font.glyph_width) : (col += 1) {
                    if (bits & (@as(u8, 1) << @intCast(font.glyph_width - 1 - col)) == 0) continue;
                    var dy: u32 = 0;
                    while (dy < scale) : (dy += 1) {
                        var dx: u32 = 0;
                        while (dx < scale) : (dx += 1) {
                            self.set(
                                @intCast(cursor + @as(i32, @intCast(col * scale + dx))),
                                @intCast(y + @as(i32, @intCast(row * scale + dy))),
                                color,
                            );
                        }
                    }
                }
            }
            cursor += @intCast(font.glyph_width * scale + scale);
        }
    }

    pub fn textWidth(str: []const u8, scale: u32) u32 {
        return font.textWidth(str, scale);
    }
};

test "hexColor parses and falls back" {
    try std.testing.expectEqual(@as(Color, 0x7aa2f7), hexColor("#7aa2f7", 0));
    try std.testing.expectEqual(@as(Color, 0x123456), hexColor("#12345", 0x123456));
}

test "canvas draws text inside bounds" {
    var pixels = [_]Color{0} ** (60 * 16);
    const canvas = Canvas.init(60, 16, &pixels);
    canvas.fill(0x111318);
    canvas.text("Kairo 12:34", 0, 1, 0xe6e8ef, 2);
    var lit: usize = 0;
    for (pixels) |p| {
        if (p == 0xe6e8ef) lit += 1;
    }
    try std.testing.expect(lit > 50);
    // Drawing off the right edge must not panic.
    canvas.text("Kairo 12:34", 55, 1, 0xe6e8ef, 2);
}
