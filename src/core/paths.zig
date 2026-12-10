const std = @import("std");

pub const Paths = struct {
    alloc: std.mem.Allocator,
    config_dir: []u8,
    data_dir: []u8,
    cache_dir: []u8,
    runtime_dir: []u8,

    pub fn deinit(self: *Paths) void {
        self.alloc.free(self.config_dir);
        self.alloc.free(self.data_dir);
        self.alloc.free(self.cache_dir);
        self.alloc.free(self.runtime_dir);
    }

    pub fn configFile(self: *const Paths, alloc: std.mem.Allocator) ![]u8 {
        return std.fs.path.join(alloc, &.{ self.config_dir, "config.json" });
    }

    pub fn backupsDir(self: *const Paths, alloc: std.mem.Allocator) ![]u8 {
        return std.fs.path.join(alloc, &.{ self.config_dir, "backups" });
    }

    pub fn themesDir(self: *const Paths, alloc: std.mem.Allocator) ![]u8 {
        return std.fs.path.join(alloc, &.{ self.data_dir, "themes" });
    }

    pub fn uiDir(self: *const Paths, alloc: std.mem.Allocator) ![]u8 {
        return std.fs.path.join(alloc, &.{ self.data_dir, "ui" });
    }

    pub fn dataFile(self: *const Paths, alloc: std.mem.Allocator, name: []const u8) ![]u8 {
        return std.fs.path.join(alloc, &.{ self.data_dir, name });
    }

    pub fn socketPath(self: *const Paths, alloc: std.mem.Allocator) ![]u8 {
        return std.fs.path.join(alloc, &.{ self.runtime_dir, "kairo.sock" });
    }
};

fn envOwned(alloc: std.mem.Allocator, name: []const u8) !?[]u8 {
    const v = std.posix.getenv(name) orelse return null;
    if (v.len == 0) return null;
    return try alloc.dupe(u8, v);
}

fn envOr(alloc: std.mem.Allocator, name: []const u8, fallback: []const u8) ![]u8 {
    if (try envOwned(alloc, name)) |v| return v;
    if (std.posix.getenv("HOME")) |home| {
        return std.fs.path.join(alloc, &.{ home, fallback });
    }
    return std.fs.path.join(alloc, &.{ "/tmp", fallback });
}

/// Resolve XDG paths. `KAIRO_DATA_DIR` overrides the runtime data directory,
/// which is what the dev tree and the installer use.
pub fn resolve(alloc: std.mem.Allocator) !Paths {
    const config_dir = try envOr(alloc, "XDG_CONFIG_HOME", ".config");
    errdefer alloc.free(config_dir);
    const cfg = try std.fs.path.join(alloc, &.{ config_dir, "kairo" });
    alloc.free(config_dir);

    const data_dir = if (try envOwned(alloc, "KAIRO_DATA_DIR")) |d| d else blk: {
        break :blk try std.fs.path.join(alloc, &.{"/usr/local/share/kairo"});
    };
    errdefer alloc.free(data_dir);

    const cache_dir = try envOr(alloc, "XDG_CACHE_HOME", ".cache");
    errdefer alloc.free(cache_dir);

    const runtime_dir = blk: {
        if (try envOwned(alloc, "XDG_RUNTIME_DIR")) |d| break :blk d;
        const uid = std.os.linux.getuid();
        break :blk try std.fmt.allocPrint(alloc, "/tmp/kairo-runtime-{d}", .{uid});
    };
    errdefer alloc.free(runtime_dir);

    return .{
        .alloc = alloc,
        .config_dir = cfg,
        .data_dir = data_dir,
        .cache_dir = cache_dir,
        .runtime_dir = runtime_dir,
    };
}

/// Make the directories Kairo writes to. Runtime dir is private (0700).
pub fn ensureRuntimeDirs(paths: *const Paths) !void {
    try std.fs.cwd().makePath(paths.config_dir);
    try std.fs.cwd().makePath(paths.cache_dir);
    try std.fs.cwd().makePath(paths.runtime_dir);
    chmodPath(paths.runtime_dir, 0o700);
}

/// Best-effort chmod that never panics: the runtime directory must be private
/// so other local users cannot read session state.
pub fn chmodPath(path: []const u8, mode: std.posix.mode_t) void {
    var buf: [std.fs.max_path_bytes]u8 = undefined;
    const z = std.fmt.bufPrintZ(&buf, "{s}", .{path}) catch return;
    _ = std.os.linux.fchmodat(std.os.linux.AT.FDCWD, z.ptr, mode, 0);
}

pub fn exists(path: []const u8) bool {
    std.fs.cwd().access(path, .{}) catch return false;
    return true;
}

/// Search order for data files: explicit env dir, then install prefixes,
/// then the source tree (so `zig build run` works uninstalled).
pub fn findDataDir(alloc: std.mem.Allocator) ![]u8 {
    if (std.posix.getenv("KAIRO_DATA_DIR")) |d| {
        if (d.len > 0) return alloc.dupe(u8, d);
    }
    const candidates = [_][]const u8{
        "data",
        "/usr/local/share/kairo",
        "/usr/share/kairo",
    };
    for (candidates) |cand| {
        var buf: [std.fs.max_path_bytes]u8 = undefined;
        const probe = std.fmt.bufPrint(&buf, "{s}/themes", .{cand}) catch continue;
        if (exists(probe)) return alloc.dupe(u8, cand);
    }
    return alloc.dupe(u8, "/usr/local/share/kairo");
}
