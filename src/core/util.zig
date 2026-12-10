const std = @import("std");

pub const max_config_bytes = 1024 * 1024;

/// Read a whole file, refusing anything larger than `max`.
pub fn readFile(alloc: std.mem.Allocator, path: []const u8, max: usize) ![]u8 {
    var file = try std.fs.cwd().openFile(path, .{});
    defer file.close();
    const stat = try file.stat();
    if (stat.size > max) return error.FileTooBig;
    return try file.readToEndAlloc(alloc, max);
}

/// Write `bytes` to `path` through a sibling temporary file and an atomic
/// rename, so an interrupted write never leaves a truncated config behind.
pub fn writeAtomic(path: []const u8, bytes: []const u8) !void {
    const dir_path = std.fs.path.dirname(path) orelse ".";
    var dir = try std.fs.cwd().openDir(dir_path, .{});
    defer dir.close();

    const base = std.fs.path.basename(path);
    var tmp_buf: [std.fs.max_path_bytes]u8 = undefined;
    const tmp_name = try std.fmt.bufPrint(&tmp_buf, ".{s}.tmp-{d}", .{ base, std.crypto.random.int(u32) });

    {
        var tmp = try dir.createFile(tmp_name, .{ .truncate = true, .mode = 0o600 });
        errdefer dir.deleteFile(tmp_name) catch {};
        defer tmp.close();
        try tmp.writeAll(bytes);
        try tmp.sync();
    }
    try dir.rename(tmp_name, base);
}

pub fn isHexColor(s: []const u8) bool {
    if (s.len != 7 and s.len != 4) return false;
    if (s[0] != '#') return false;
    for (s[1..]) |ch| {
        if (!std.ascii.isHex(ch)) return false;
    }
    return true;
}

/// Expand #rgb to #rrggbb and return lower-case hex.
pub fn normalizeHex(alloc: std.mem.Allocator, s: []const u8) ![]u8 {
    if (!isHexColor(s)) return error.InvalidColor;
    if (s.len == 7) return std.ascii.allocLowerString(alloc, s);
    const out = try alloc.alloc(u8, 7);
    out[0] = '#';
    out[1] = std.ascii.toLower(s[1]);
    out[2] = std.ascii.toLower(s[1]);
    out[3] = std.ascii.toLower(s[2]);
    out[4] = std.ascii.toLower(s[2]);
    out[5] = std.ascii.toLower(s[3]);
    out[6] = std.ascii.toLower(s[3]);
    return out;
}

fn channel(hex: []const u8, i: usize) f64 {
    const byte = std.fmt.parseInt(u8, hex[1 + i * 2 .. 3 + i * 2], 16) catch 0;
    return @as(f64, @floatFromInt(byte)) / 255.0;
}

fn linearize(v: f64) f64 {
    return if (v <= 0.03928) v / 12.92 else std.math.pow(f64, (v + 0.055) / 1.055, 2.4);
}

/// WCAG relative luminance, used to pick readable foregrounds for themes.
pub fn luminance(hex: []const u8) f64 {
    if (!isHexColor(hex) or hex.len != 7) return 0.0;
    return 0.2126 * linearize(channel(hex, 0)) + 0.7152 * linearize(channel(hex, 1)) + 0.0722 * linearize(channel(hex, 2));
}

pub fn contrastRatio(a: []const u8, b: []const u8) f64 {
    const la = luminance(a);
    const lb = luminance(b);
    const hi = @max(la, lb);
    const lo = @min(la, lb);
    return (hi + 0.05) / (lo + 0.05);
}

pub fn readableOn(hex: []const u8) []const u8 {
    return if (contrastRatio(hex, "#ffffff") >= contrastRatio(hex, "#111318")) "#ffffff" else "#111318";
}

pub fn isSlug(s: []const u8) bool {
    if (s.len == 0 or s.len > 64) return false;
    for (s) |ch| {
        if (!(std.ascii.isAlphanumeric(ch) or ch == '-' or ch == '_')) return false;
    }
    return true;
}

pub fn freeStrings(alloc: std.mem.Allocator, list: [][]const u8) void {
    for (list) |s| alloc.free(s);
    alloc.free(list);
}

pub fn eqlIgnoreCase(a: []const u8, b: []const u8) bool {
    return std.ascii.eqlIgnoreCase(a, b);
}
