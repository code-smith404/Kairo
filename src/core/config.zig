//! Kairo configuration: typed defaults, validation, loss-aware saving and
//! timestamped backups. Allocations use the caller's allocator; CLI and
//! server paths pass an arena so a config lives for one request.

const std = @import("std");
const keys = @import("../wm/keys.zig");
const rules = @import("../wm/rules.zig");
const layout = @import("../wm/layout.zig");
const defaults = @import("../wm/defaults.zig");
const util = @import("util.zig");

pub const schema_version: u32 = 1;

pub const General = struct {
    terminal: []const u8 = "foot",
    launcher: []const u8 = "rofi -show drun",
    file_manager: []const u8 = "thunar",
    startup: []const []const u8 = &.{},
    focus_follows_mouse: bool = false,
    repeat_delay_ms: u32 = 40,
    repeat_rate: u32 = 25,
};

pub const Appearance = struct {
    theme: []const u8 = "kairo-ink",
    accent: []const u8 = "#7aa2f7",
    background: []const u8 = "#0e1116",
    foreground: []const u8 = "#e6e8ef",
    font: []const u8 = "Inter 10",
    gaps: i32 = 8,
    border_width: i32 = 2,
    corner_radius: i32 = 8,
    animations: bool = false,
    animation_ms: u32 = 140,
};

pub const Bar = struct {
    enabled: bool = true,
    position: []const u8 = "top",
    height: i32 = 30,
    background: []const u8 = "#12151c",
    foreground: []const u8 = "#e6e8ef",
    modules_left: []const []const u8 = &.{ "workspaces", "title" },
    modules_center: []const []const u8 = &.{"clock"},
    modules_right: []const []const u8 = &.{ "audio", "network", "battery", "tray" },
    clock_format: []const u8 = "%H:%M",
    battery_warn: u8 = 15,
    show_percentage: bool = false,
};

pub const LayoutCfg = struct {
    default: []const u8 = "tile",
    main_factor: f32 = 0.6,
    master_count: u32 = 1,
    main_position: []const u8 = "left",
    gaps_inner: i32 = 8,
    gaps_outer: i32 = 8,
    smart_gaps: bool = true,
};

pub const default_workspace_names = [_][]const u8{ "1", "2", "3", "4", "5", "6", "7", "8", "9" };

pub const Workspaces = struct {
    count: u32 = defaults_bindings_count,
    names: []const []const u8 = &default_workspace_names,
    remember_focus: bool = true,
};

const defaults_bindings_count: u32 = 9;

pub const Notifications = struct {
    enabled: bool = true,
    timeout_ms: u32 = 6000,
    max_visible: u32 = 3,
    position: []const u8 = "top-right",
    do_not_disturb: bool = false,
};

pub const Config = struct {
    version: u32 = schema_version,
    general: General = .{},
    appearance: Appearance = .{},
    bar: Bar = .{},
    layout: LayoutCfg = .{},
    workspaces: Workspaces = .{},
    keys: []const keys.Binding = &defaults.default_bindings,
    rules: []const rules.Rule = &.{},
    notifications: Notifications = .{},
};

pub fn toJson(alloc: std.mem.Allocator, cfg: Config) ![]u8 {
    var out = std.ArrayList(u8).init(alloc);
    errdefer out.deinit();
    try std.json.stringify(cfg, .{ .whitespace = .indent_2 }, out.writer());
    try out.append('\n');
    return out.toOwnedSlice();
}

pub fn parse(alloc: std.mem.Allocator, text: []const u8) !Config {
    return std.json.parseFromSliceLeaky(Config, alloc, text, .{
        .ignore_unknown_fields = true,
        .allocate = .alloc_always,
    });
}

pub fn loadFile(alloc: std.mem.Allocator, path: []const u8) !Config {
    const text = util.readFile(alloc, path, util.max_config_bytes) catch |err| switch (err) {
        error.FileNotFound => return .{},
        else => return err,
    };
    return parse(alloc, text);
}

const known_sections = [_][]const u8{
    "version", "general", "appearance", "bar", "layout", "workspaces", "keys", "rules", "notifications",
};

pub const SaveOptions = struct {
    backup: bool = true,
    max_backups: usize = 5,
};

pub const SaveOutcome = struct {
    created: bool,
    backup_path: ?[]u8,
};

/// Merge `cfg` into the on-disk document so top-level keys written by newer
/// Kairo versions survive a save from an older one.
fn mergeJson(alloc: std.mem.Allocator, cfg: Config, existing: ?[]const u8) ![]u8 {
    var root: std.json.Value = .{ .object = std.json.ObjectMap.init(alloc) };
    if (existing) |text| {
        if (std.json.parseFromSliceLeaky(std.json.Value, alloc, text, .{})) |value| {
            if (value == .object) root = value;
        } else |_| {}
    }
    const typed_text = try toJson(alloc, cfg);
    const typed = try std.json.parseFromSliceLeaky(std.json.Value, alloc, typed_text, .{});
    for (known_sections) |section| {
        if (typed.object.get(section)) |value| {
            try root.object.put(section, value);
        }
    }
    var out = std.ArrayList(u8).init(alloc);
    try std.json.stringify(root, .{ .whitespace = .indent_2 }, out.writer());
    try out.append('\n');
    return out.toOwnedSlice();
}

fn backupExisting(alloc: std.mem.Allocator, path: []const u8, max: usize) !?[]u8 {
    const text = util.readFile(alloc, path, util.max_config_bytes) catch |err| switch (err) {
        error.FileNotFound => return null,
        else => return err,
    };
    defer alloc.free(text);

    const dir_path = std.fs.path.dirname(path) orelse ".";
    const backup_dir = try std.fs.path.join(alloc, &.{ dir_path, "backups" });
    defer alloc.free(backup_dir);
    try std.fs.cwd().makePath(backup_dir);

    var stamp_buf: [64]u8 = undefined;
    const stamp = std.fmt.bufPrint(&stamp_buf, "config-{d}.json", .{std.time.milliTimestamp()}) catch "config-backup.json";
    const backup_path = try std.fs.path.join(alloc, &.{ backup_dir, stamp });
    errdefer alloc.free(backup_path);
    util.writeAtomic(backup_path, text) catch |err| {
        alloc.free(backup_path);
        return err;
    };

    // Trim to the newest `max` backups (names sort by creation time).
    if (max > 0) {
        var dir = std.fs.cwd().openDir(backup_dir, .{ .iterate = true }) catch return backup_path;
        defer dir.close();
        var names = std.ArrayList([]u8).init(alloc);
        defer {
            for (names.items) |n| alloc.free(n);
            names.deinit();
        }
        var it = dir.iterate();
        while (it.next() catch null) |entry| {
            if (entry.kind != .file) continue;
            if (!std.mem.startsWith(u8, entry.name, "config-")) continue;
            if (!std.mem.endsWith(u8, entry.name, ".json")) continue;
            names.append(alloc.dupe(u8, entry.name) catch continue) catch continue;
        }
        if (names.items.len > max) {
            std.mem.sort([]u8, names.items, {}, struct {
                fn lessThan(_: void, a: []u8, b: []u8) bool {
                    return std.mem.order(u8, a, b) == .lt;
                }
            }.lessThan);
            const remove = names.items.len - max;
            for (names.items[0..remove]) |name| {
                dir.deleteFile(name) catch {};
            }
        }
    }
    return backup_path;
}

pub fn saveFile(alloc: std.mem.Allocator, path: []const u8, cfg: Config, options: SaveOptions) !SaveOutcome {
    const dir_path = std.fs.path.dirname(path) orelse ".";
    try std.fs.cwd().makePath(dir_path);

    const existing = util.readFile(alloc, path, util.max_config_bytes) catch |err| switch (err) {
        error.FileNotFound => null,
        else => return err,
    };
    defer if (existing) |text| alloc.free(text);

    var backup_path: ?[]u8 = null;
    errdefer if (backup_path) |p| alloc.free(p);
    if (options.backup and existing != null) {
        backup_path = try backupExisting(alloc, path, options.max_backups);
    }

    const merged = try mergeJson(alloc, cfg, existing);
    defer alloc.free(merged);
    try util.writeAtomic(path, merged);

    return .{ .created = existing == null, .backup_path = backup_path };
}

pub fn validate(alloc: std.mem.Allocator, cfg: Config) ![][]const u8 {
    var errs = std.ArrayList([]const u8).init(alloc);
    errdefer {
        for (errs.items) |e| alloc.free(e);
        errs.deinit();
    }
    const add = struct {
        fn err(list: *std.ArrayList([]const u8), a: std.mem.Allocator, comptime fmt: []const u8, args: anytype) !void {
            try list.append(try std.fmt.allocPrint(a, fmt, args));
        }
    }.err;

    if (cfg.version != schema_version) {
        try add(&errs, alloc, "version {d} is not supported (expected {d})", .{ cfg.version, schema_version });
    }
    if (cfg.general.terminal.len == 0) try add(&errs, alloc, "general.terminal must not be empty", .{});
    if (cfg.general.launcher.len == 0) try add(&errs, alloc, "general.launcher must not be empty", .{});
    for (cfg.general.startup, 0..) |entry, i| {
        if (entry.len == 0) try add(&errs, alloc, "general.startup[{d}] is empty", .{i});
    }

    const colors = [_]struct { name: []const u8, value: []const u8 }{
        .{ .name = "appearance.accent", .value = cfg.appearance.accent },
        .{ .name = "appearance.background", .value = cfg.appearance.background },
        .{ .name = "appearance.foreground", .value = cfg.appearance.foreground },
        .{ .name = "bar.background", .value = cfg.bar.background },
        .{ .name = "bar.foreground", .value = cfg.bar.foreground },
    };
    for (colors) |color| {
        if (!util.isHexColor(color.value)) {
            try add(&errs, alloc, "{s} must be #rgb or #rrggbb, got '{s}'", .{ color.name, color.value });
        }
    }
    if (!util.isSlug(cfg.appearance.theme)) {
        try add(&errs, alloc, "appearance.theme must be a short slug (a-z, 0-9, -)", .{});
    }
    if (cfg.appearance.font.len == 0) try add(&errs, alloc, "appearance.font must not be empty", .{});
    if (cfg.appearance.gaps < 0 or cfg.appearance.gaps > 64) try add(&errs, alloc, "appearance.gaps must be 0..64", .{});
    if (cfg.appearance.border_width < 0 or cfg.appearance.border_width > 16) try add(&errs, alloc, "appearance.border_width must be 0..16", .{});
    if (cfg.appearance.corner_radius < 0 or cfg.appearance.corner_radius > 32) try add(&errs, alloc, "appearance.corner_radius must be 0..32", .{});
    if (cfg.appearance.animation_ms > 2000) try add(&errs, alloc, "appearance.animation_ms must be <= 2000", .{});

    if (!std.mem.eql(u8, cfg.bar.position, "top") and !std.mem.eql(u8, cfg.bar.position, "bottom")) {
        try add(&errs, alloc, "bar.position must be 'top' or 'bottom'", .{});
    }
    if (cfg.bar.height < 16 or cfg.bar.height > 80) try add(&errs, alloc, "bar.height must be 16..80", .{});
    if (cfg.bar.clock_format.len == 0) try add(&errs, alloc, "bar.clock_format must not be empty", .{});
    const known_modules = [_][]const u8{ "workspaces", "title", "clock", "audio", "network", "battery", "tray", "cpu", "memory", "launcher" };
    const module_lists = [_]struct { name: []const u8, items: []const []const u8 }{
        .{ .name = "bar.modules_left", .items = cfg.bar.modules_left },
        .{ .name = "bar.modules_center", .items = cfg.bar.modules_center },
        .{ .name = "bar.modules_right", .items = cfg.bar.modules_right },
    };
    for (module_lists) |list| {
        for (list.items) |module| {
            var known = false;
            for (known_modules) |candidate| {
                if (std.mem.eql(u8, module, candidate)) {
                    known = true;
                    break;
                }
            }
            if (!known) try add(&errs, alloc, "{s}: unknown module '{s}'", .{ list.name, module });
        }
    }

    if (layout.Kind.parse(cfg.layout.default) == null) {
        try add(&errs, alloc, "layout.default '{s}' is not a layout", .{cfg.layout.default});
    }
    if (cfg.layout.main_factor < 0.05 or cfg.layout.main_factor > 0.95) try add(&errs, alloc, "layout.main_factor must be 0.05..0.95", .{});
    if (cfg.layout.master_count > 16) try add(&errs, alloc, "layout.master_count must be <= 16", .{});
    if (cfg.layout.gaps_inner < 0 or cfg.layout.gaps_inner > 64) try add(&errs, alloc, "layout.gaps_inner must be 0..64", .{});
    if (cfg.layout.gaps_outer < 0 or cfg.layout.gaps_outer > 64) try add(&errs, alloc, "layout.gaps_outer must be 0..64", .{});
    const main_positions = [_][]const u8{ "left", "right", "top", "bottom" };
    var pos_ok = false;
    for (main_positions) |p| {
        if (std.mem.eql(u8, cfg.layout.main_position, p)) pos_ok = true;
    }
    if (!pos_ok) try add(&errs, alloc, "layout.main_position must be left, right, top or bottom", .{});

    if (cfg.workspaces.count == 0 or cfg.workspaces.count > 32) try add(&errs, alloc, "workspaces.count must be 1..32", .{});
    if (cfg.workspaces.names.len > 32) try add(&errs, alloc, "workspaces.names supports at most 32 entries", .{});
    for (cfg.workspaces.names, 0..) |name, i| {
        if (name.len == 0 or name.len > 24) try add(&errs, alloc, "workspaces.names[{d}] must be 1..24 characters", .{i});
    }

    for (cfg.keys, 0..) |binding, i| {
        const normalized = keys.normalize(binding) catch {
            try add(&errs, alloc, "keys[{d}] ({s} {s}): invalid modifier, key or action", .{ i, binding.mods, binding.key });
            continue;
        };
        if (normalized.action.requiresArg()) {
            if (normalized.arg == null or normalized.arg.?.len == 0) {
                try add(&errs, alloc, "keys[{d}] action '{s}' needs an argument", .{ i, normalized.action.name() });
            } else if (normalized.action == .set_layout) {
                if (layout.Kind.parse(normalized.arg.?) == null) {
                    try add(&errs, alloc, "keys[{d}] has unknown layout '{s}'", .{ i, normalized.arg.? });
                }
            } else if (normalized.action == .workspace or normalized.action == .move_to_workspace) {
                const index = std.fmt.parseInt(u32, normalized.arg.?, 10) catch 0;
                if (index < 1 or index > cfg.workspaces.count) {
                    try add(&errs, alloc, "keys[{d}] workspace '{s}' is outside 1..{d}", .{ i, normalized.arg.?, cfg.workspaces.count });
                }
            }
        }
        if (normalized.action == .toggle_layout or normalized.action == .set_layout) {
            // no extra argument requirements beyond the above
        }
    }
    if (keys.findDuplicate(cfg.keys)) |dup| {
        try add(&errs, alloc, "keys[{d}] and keys[{d}] use the same shortcut", .{ dup.first, dup.second });
    }

    for (cfg.rules, 0..) |rule, i| {
        if (rule.workspace) |ws| {
            if (ws < 1 or ws > cfg.workspaces.count) try add(&errs, alloc, "rules[{d}].workspace must be 1..{d}", .{ i, cfg.workspaces.count });
        }
    }

    if (cfg.notifications.timeout_ms < 500 or cfg.notifications.timeout_ms > 60000) {
        try add(&errs, alloc, "notifications.timeout_ms must be 500..60000", .{});
    }
    if (cfg.notifications.max_visible == 0 or cfg.notifications.max_visible > 10) {
        try add(&errs, alloc, "notifications.max_visible must be 1..10", .{});
    }
    const positions = [_][]const u8{ "top-right", "top-left", "bottom-right", "bottom-left", "top-center" };
    var npos_ok = false;
    for (positions) |p| {
        if (std.mem.eql(u8, cfg.notifications.position, p)) npos_ok = true;
    }
    if (!npos_ok) try add(&errs, alloc, "notifications.position is not supported", .{});

    return errs.toOwnedSlice();
}

pub fn freeErrors(alloc: std.mem.Allocator, errs: [][]const u8) void {
    for (errs) |e| alloc.free(e);
    alloc.free(errs);
}
