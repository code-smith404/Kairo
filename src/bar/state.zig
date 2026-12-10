//! Bar state: compositor status parsing, clock formatting and the small
//! system readers (battery, network, audio). Pure logic plus /sys reads;
//! unit-tested without Wayland or a compositor.

const std = @import("std");

/// Parsed `kairo ctl state` message from the compositor.
pub const CompositorState = struct {
    workspace: u32 = 1,
    workspace_count: u32 = 9,
    focused_title: []const u8 = "",
};

pub fn parseState(message: []const u8) ?CompositorState {
    var result = CompositorState{};
    var saw_workspace = false;
    var it = std.mem.splitSequence(u8, message, ", ");
    while (it.next()) |field| {
        if (std.mem.startsWith(u8, field, "workspace ")) {
            result.workspace = std.fmt.parseInt(u32, field["workspace ".len..], 10) catch return null;
            saw_workspace = true;
        } else if (std.mem.startsWith(u8, field, "title ")) {
            result.focused_title = field["title ".len..];
        }
    }
    return if (saw_workspace) result else null;
}

/// Formats a strftime-ish pattern with the subset the bar documents:
/// %H %M %S %d %m %Y. Unknown sequences pass through untouched.
pub fn formatClock(buf: []u8, pattern: []const u8, epoch_secs: i64) []const u8 {
    const epoch: std.time.epoch.EpochSeconds = .{ .secs = @intCast(@max(0, epoch_secs)) };
    const day = epoch.getEpochDay();
    const year_day = day.calculateYearDay();
    const month_day = year_day.calculateMonthDay();
    const day_secs = epoch.getDaySeconds();

    var out = std.io.fixedBufferStream(buf);
    const w = out.writer();
    var i: usize = 0;
    while (i < pattern.len) : (i += 1) {
        if (pattern[i] != '%' or i + 1 >= pattern.len) {
            w.writeByte(pattern[i]) catch break;
            continue;
        }
        i += 1;
        switch (pattern[i]) {
            'H' => w.print("{d:0>2}", .{day_secs.getHoursIntoDay()}) catch break,
            'M' => w.print("{d:0>2}", .{day_secs.getMinutesIntoHour()}) catch break,
            'S' => w.print("{d:0>2}", .{day_secs.getSecondsIntoMinute()}) catch break,
            'd' => w.print("{d:0>2}", .{month_day.day_index + 1}) catch break,
            'm' => w.print("{d:0>2}", .{month_day.month.numeric()}) catch break,
            'Y' => w.print("{d}", .{year_day.year}) catch break,
            '%' => w.writeByte('%') catch break,
            else => {
                w.writeByte('%') catch break;
                w.writeByte(pattern[i]) catch break;
            },
        }
    }
    return out.getWritten();
}

pub const Battery = struct {
    percent: u8 = 0,
    charging: bool = false,
    present: bool = false,
};

/// Reads the first power supply that reports a capacity. Absence is normal
/// (desktops); callers hide the module then.
pub fn readBattery() Battery {
    var dir = std.fs.openDirAbsolute("/sys/class/power_supply", .{ .iterate = true }) catch return .{};
    defer dir.close();
    var it = dir.iterate();
    while (it.next() catch null) |entry| {
        if (entry.kind != .directory) continue;
        var cap_buf: [256]u8 = undefined;
        const cap_path = std.fmt.bufPrint(&cap_buf, "{s}/capacity", .{entry.name}) catch continue;
        const cap_text = dir.readFileAlloc(std.heap.page_allocator, cap_path, 32) catch continue;
        defer std.heap.page_allocator.free(cap_text);
        const percent = std.fmt.parseInt(u8, std.mem.trim(u8, cap_text, " \n\t"), 10) catch continue;
        if (percent > 100) continue;

        var status_buf: [256]u8 = undefined;
        const status_path = std.fmt.bufPrint(&status_buf, "{s}/status", .{entry.name}) catch continue;
        const state = dir.readFileAlloc(std.heap.page_allocator, status_path, 64) catch "";
        defer if (state.len > 0) std.heap.page_allocator.free(state);
        const charging = std.mem.indexOf(u8, state, "Charging") != null or
            std.mem.indexOf(u8, state, "Full") != null;
        return .{ .percent = percent, .charging = charging, .present = true };
    }
    return .{};
}

pub const Network = struct {
    name: []const u8 = "",
    up: bool = false,
    present: bool = false,
};

/// Reads operstate of the first non-loopback interface.
pub fn readNetwork(buf: []u8) Network {
    var dir = std.fs.openDirAbsolute("/sys/class/net", .{ .iterate = true }) catch return .{};
    defer dir.close();
    var it = dir.iterate();
    while (it.next() catch null) |entry| {
        if (std.mem.eql(u8, entry.name, "lo")) continue;
        var path_buf: [256]u8 = undefined;
        const path = std.fmt.bufPrint(&path_buf, "{s}/operstate", .{entry.name}) catch continue;
        const state = dir.readFileAlloc(std.heap.page_allocator, path, 4096) catch continue;
        defer std.heap.page_allocator.free(state);
        const trimmed = std.mem.trim(u8, state, " \n\t");
        const name = std.fmt.bufPrint(buf, "{s}", .{entry.name}) catch continue;
        return .{
            .name = name,
            .up = std.mem.eql(u8, trimmed, "up"),
            .present = true,
        };
    }
    return .{};
}

test "parseState reads workspace and title" {
    const parsed = parseState("workspace 3, layout tile, views 2, focused one, hovered two, title Footnotes").?;
    try std.testing.expectEqual(@as(u32, 3), parsed.workspace);
    try std.testing.expectEqualStrings("Footnotes", parsed.focused_title);
    try std.testing.expect(parseState("pong") == null);
}

test "formatClock handles the documented specifiers" {
    var buf: [64]u8 = undefined;
    // 2026-02-14 07:45:07 UTC as a fixed epoch for stable assertions.
    const epoch: i64 = 1771055107;
    try std.testing.expectEqualStrings("07:45", formatClock(&buf, "%H:%M", epoch));
    try std.testing.expectEqualStrings("07:45:07", formatClock(&buf, "%H:%M:%S", epoch));
    try std.testing.expectEqualStrings("14/02/2026", formatClock(&buf, "%d/%m/%Y", epoch));
    try std.testing.expectEqualStrings("%H", formatClock(&buf, "%%H", epoch));
}

/// Reads the default sink volume in percent via wpctl (PipeWire). Returns
/// null when wpctl is missing, fails, or reports muted.
pub fn readAudio(alloc: std.mem.Allocator) ?u8 {
    const result = std.process.Child.run(.{
        .allocator = alloc,
        .argv = &.{ "wpctl", "get-volume", "@DEFAULT_AUDIO_SINK@" },
    }) catch return null;
    defer alloc.free(result.stdout);
    defer alloc.free(result.stderr);
    const exited = switch (result.term) {
        .Exited => |code| code == 0,
        else => false,
    };
    if (!exited) return null;
    const start = std.mem.indexOf(u8, result.stdout, "Volume: ") orelse return null;
    if (std.mem.indexOf(u8, result.stdout[start..], "[MUTED]") != null) return 0;
    const value = std.fmt.parseFloat(f32, std.mem.trim(u8, result.stdout[start + "Volume: ".len ..], " \n\t")) catch return null;
    if (value < 0 or value > 1.5) return null;
    return @intFromFloat(@round(std.math.clamp(value, 0, 1) * 100));
}

test "readers tolerate missing hardware" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    // Must not crash whether or not this machine has a battery.
    _ = readBattery();
    var name_buf: [64]u8 = undefined;
    _ = readNetwork(&name_buf);
    _ = readAudio(arena.allocator());
}
