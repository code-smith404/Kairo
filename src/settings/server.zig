//! Kairo settings service. A loopback-only HTTP server that serves the
//! settings UI and edits config.json through the validated, backed-up path.

const std = @import("std");
const config = @import("../core/config.zig");
const theme = @import("../core/theme.zig");
const paths_mod = @import("../core/paths.zig");
const util = @import("../core/util.zig");
const ipc = @import("../core/ipc.zig");
const version = @import("../core/version.zig");

const max_body = 512 * 1024;

const static_files = [_]struct { path: []const u8, file: []const u8, mime: []const u8 }{
    .{ .path = "/", .file = "index.html", .mime = "text/html; charset=utf-8" },
    .{ .path = "/index.html", .file = "index.html", .mime = "text/html; charset=utf-8" },
    .{ .path = "/app.css", .file = "app.css", .mime = "text/css; charset=utf-8" },
    .{ .path = "/app.js", .file = "app.js", .mime = "text/javascript; charset=utf-8" },
    .{ .path = "/favicon.svg", .file = "favicon.svg", .mime = "image/svg+xml" },
    .{ .path = "/logo.svg", .file = "logo.svg", .mime = "image/svg+xml" },
};

pub fn run(alloc: std.mem.Allocator, args: []const []const u8) !u8 {
    var port: u16 = 0;
    var open_browser = false;
    var ui_override: ?[]const u8 = null;
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        if (std.mem.eql(u8, args[i], "--port") and i + 1 < args.len) {
            port = std.fmt.parseInt(u16, args[i + 1], 10) catch 0;
            i += 1;
        } else if (std.mem.eql(u8, args[i], "--open")) {
            open_browser = true;
        } else if (std.mem.eql(u8, args[i], "--ui-dir") and i + 1 < args.len) {
            ui_override = args[i + 1];
            i += 1;
        }
    }

    var paths = try paths_mod.resolve(alloc);
    defer paths.deinit();
    try paths_mod.ensureRuntimeDirs(&paths);

    const ui_dir = if (ui_override) |d| blk: {
        break :blk try alloc.dupe(u8, d);
    } else if (std.posix.getenv("KAIRO_UI_DIR")) |d| blk: {
        break :blk try alloc.dupe(u8, d);
    } else blk: {
        const data = try paths_mod.findDataDir(alloc);
        defer alloc.free(data);
        break :blk try std.fs.path.join(alloc, &.{ data, "ui" });
    };
    defer alloc.free(ui_dir);

    const addr = try std.net.Address.parseIp("127.0.0.1", port);
    var listener = try addr.listen(.{ .reuse_address = true });
    defer listener.deinit();
    const actual_port = listener.listen_address.getPort();
    const url = try std.fmt.allocPrint(alloc, "http://127.0.0.1:{d}/", .{actual_port});
    defer alloc.free(url);
    try std.io.getStdOut().writer().print(
        "Kairo Settings\n  {s}\n  config: {s}\n\nPress Ctrl+C to stop.\n",
        .{ url, paths.config_dir },
    );

    if (open_browser) {
        var child = std.process.Child.init(&.{ "xdg-open", url }, alloc);
        child.stdin_behavior = .Ignore;
        child.stdout_behavior = .Ignore;
        child.stderr_behavior = .Ignore;
        if (child.spawn()) |_| {
            _ = child.wait() catch {};
        } else |_| {}
    }

    while (true) {
        const conn = listener.accept() catch |err| {
            std.log.warn("settings accept failed: {s}", .{@errorName(err)});
            continue;
        };
        handleConnection(alloc, conn.stream, &paths, ui_dir) catch |err| {
            std.log.warn("settings request failed: {s}", .{@errorName(err)});
        };
        conn.stream.close();
    }
}

const Request = struct {
    method: []const u8,
    target: []const u8,
    body: []const u8,
    content_type: []const u8,
    host: []const u8,
};

fn headerValue(headers: []const u8, name: []const u8) []const u8 {
    var lines = std.mem.splitSequence(u8, headers, "\r\n");
    _ = lines.next();
    while (lines.next()) |line| {
        const colon = std.mem.indexOfScalar(u8, line, ':') orelse continue;
        const key = std.mem.trim(u8, line[0..colon], " \t");
        if (std.ascii.eqlIgnoreCase(key, name)) {
            return std.mem.trim(u8, line[colon + 1 ..], " \t");
        }
    }
    return "";
}

fn readRequest(alloc: std.mem.Allocator, stream: std.net.Stream) !Request {
    var buf = std.ArrayList(u8).init(alloc);
    var chunk: [8192]u8 = undefined;
    var header_end: ?usize = null;
    var content_length: usize = 0;

    while (true) {
        const n = try stream.read(&chunk);
        if (n == 0) break;
        try buf.appendSlice(chunk[0..n]);
        if (header_end == null) {
            if (std.mem.indexOf(u8, buf.items, "\r\n\r\n")) |idx| {
                header_end = idx + 4;
                const headers = buf.items[0..idx];
                const len_text = headerValue(headers, "content-length");
                if (len_text.len > 0) content_length = std.fmt.parseInt(usize, len_text, 10) catch 0;
                if (content_length > max_body) return error.BodyTooLarge;
            }
        }
        if (header_end) |end| {
            if (buf.items.len >= end + content_length) break;
        }
        if (buf.items.len > max_body + 64 * 1024) return error.HeadersTooLarge;
    }

    const end = header_end orelse return error.MalformedRequest;
    const line_end = std.mem.indexOf(u8, buf.items[0..end], "\r\n") orelse return error.MalformedRequest;
    const request_line = buf.items[0..line_end];
    var parts = std.mem.tokenizeScalar(u8, request_line, ' ');
    const method = parts.next() orelse return error.MalformedRequest;
    const raw_target = parts.next() orelse return error.MalformedRequest;
    const target = if (std.mem.indexOfScalar(u8, raw_target, '?')) |q| raw_target[0..q] else raw_target;

    const body_start = @min(end, buf.items.len);
    const body_end = @min(body_start + content_length, buf.items.len);
    return .{
        .method = try alloc.dupe(u8, method),
        .target = try alloc.dupe(u8, target),
        .body = try alloc.dupe(u8, buf.items[body_start..body_end]),
        .content_type = try alloc.dupe(u8, headerValue(buf.items[0..end], "content-type")),
        .host = try alloc.dupe(u8, headerValue(buf.items[0..end], "host")),
    };
}

fn reason(status: u16) []const u8 {
    return switch (status) {
        200 => "OK",
        204 => "No Content",
        400 => "Bad Request",
        403 => "Forbidden",
        404 => "Not Found",
        405 => "Method Not Allowed",
        413 => "Payload Too Large",
        415 => "Unsupported Media Type",
        422 => "Unprocessable Entity",
        500 => "Internal Server Error",
        else => "Error",
    };
}

fn respond(alloc: std.mem.Allocator, stream: std.net.Stream, status: u16, ctype: []const u8, body: []const u8, extra_headers: []const u8) void {
    const header = std.fmt.allocPrint(
        alloc,
        "HTTP/1.1 {d} {s}\r\n" ++
            "Content-Type: {s}\r\n" ++
            "Content-Length: {d}\r\n" ++
            "Connection: close\r\n" ++
            "Cache-Control: no-store\r\n" ++
            "X-Content-Type-Options: nosniff\r\n" ++
            "Referrer-Policy: no-referrer\r\n" ++
            "Content-Security-Policy: default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:\r\n" ++
            "{s}\r\n",
        .{ status, reason(status), ctype, body.len, extra_headers },
    ) catch return;
    defer alloc.free(header);
    stream.writeAll(header) catch return;
    stream.writeAll(body) catch {};
}

fn respondJson(alloc: std.mem.Allocator, stream: std.net.Stream, status: u16, value: anytype) void {
    const body = std.json.stringifyAlloc(alloc, value, .{}) catch {
        respond(alloc, stream, 500, "text/plain", "internal error", "");
        return;
    };
    defer alloc.free(body);
    respond(alloc, stream, status, "application/json; charset=utf-8", body, "");
}

fn hostOnly(host: []const u8) []const u8 {
    // Strip the port, keeping bracketed IPv6 intact.
    if (host.len > 0 and host[0] == '[') {
        if (std.mem.indexOfScalar(u8, host, ']')) |idx| return host[0 .. idx + 1];
        return host;
    }
    if (std.mem.lastIndexOfScalar(u8, host, ':')) |idx| {
        if (std.mem.indexOfScalar(u8, host, ':') == idx) return host[0..idx];
    }
    return host;
}

/// Requests must arrive with a host we expect. This stops DNS-rebinding
/// attacks from a hostile page while still allowing a reverse proxy whose
/// hostname is declared in KAIRO_ALLOWED_HOSTS.
fn isAllowedHost(host: []const u8) bool {
    if (host.len == 0) return false;
    const bare = hostOnly(host);
    if (std.mem.eql(u8, bare, "localhost")) return true;
    if (std.mem.eql(u8, bare, "127.0.0.1")) return true;
    if (std.mem.eql(u8, bare, "[::1]")) return true;
    if (std.posix.getenv("KAIRO_ALLOWED_HOSTS")) |allowed| {
        var it = std.mem.tokenizeScalar(u8, allowed, ',');
        while (it.next()) |entry| {
            const candidate = std.mem.trim(u8, entry, " \t");
            if (candidate.len == 0) continue;
            if (std.mem.eql(u8, candidate, bare)) return true;
            if (candidate.len > 0 and candidate[0] == '.') {
                if (std.mem.endsWith(u8, bare, candidate)) return true;
            }
        }
    }
    return false;
}

fn isJson(req: Request) bool {
    return std.mem.startsWith(u8, req.content_type, "application/json");
}

fn handleConnection(alloc: std.mem.Allocator, stream: std.net.Stream, paths: *const paths_mod.Paths, ui_dir: []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    const a = arena.allocator();

    const req = readRequest(a, stream) catch |err| {
        const status: u16 = if (err == error.BodyTooLarge) 413 else 400;
        respond(a, stream, status, "text/plain; charset=utf-8", "bad request\n", "");
        return;
    };
    if (!isAllowedHost(req.host)) {
        respond(a, stream, 403, "text/plain; charset=utf-8", "forbidden host\n", "");
        return;
    }

    if (std.mem.eql(u8, req.method, "GET")) {
        if (std.mem.eql(u8, req.target, "/api/state")) return sendState(a, stream, paths);
        if (std.mem.eql(u8, req.target, "/api/export")) {
            const cfg = try loadConfig(a, paths);
            const body = try config.toJson(a, cfg);
            const disposition = "Content-Disposition: attachment; filename=\"kairo-config.json\"\r\n";
            respond(a, stream, 200, "application/json; charset=utf-8", body, disposition);
            return;
        }
        return sendStatic(a, stream, ui_dir, req.target);
    }

    if (std.mem.eql(u8, req.method, "PUT") and std.mem.eql(u8, req.target, "/api/config")) {
        if (!isJson(req)) return respondJson(a, stream, 415, .{ .ok = false, .message = "expected application/json" });
        return saveFromBody(a, stream, paths, req.body);
    }
    if (std.mem.eql(u8, req.method, "POST") and std.mem.eql(u8, req.target, "/api/theme")) {
        if (!isJson(req)) return respondJson(a, stream, 415, .{ .ok = false, .message = "expected application/json" });
        const Body = struct { name: []const u8 };
        const parsed = std.json.parseFromSliceLeaky(Body, a, req.body, .{ .ignore_unknown_fields = true }) catch {
            return respondJson(a, stream, 400, .{ .ok = false, .message = "invalid body" });
        };
        return applyTheme(a, stream, paths, parsed.name);
    }
    if (std.mem.eql(u8, req.method, "POST") and std.mem.eql(u8, req.target, "/api/reset")) {
        return resetConfig(a, stream, paths);
    }
    if (std.mem.eql(u8, req.method, "POST") and std.mem.eql(u8, req.target, "/api/reload")) {
        return reloadCompositor(a, stream, paths);
    }
    if (std.mem.eql(u8, req.method, "POST") or std.mem.eql(u8, req.method, "PUT")) {
        return respondJson(a, stream, 404, .{ .ok = false, .message = "unknown endpoint" });
    }
    respond(a, stream, 405, "text/plain; charset=utf-8", "method not allowed\n", "");
}

fn loadConfig(alloc: std.mem.Allocator, paths: *const paths_mod.Paths) !config.Config {
    const path = try paths.configFile(alloc);
    return config.loadFile(alloc, path) catch |err| switch (err) {
        error.FileNotFound => config.Config{},
        else => err,
    };
}

fn sendState(alloc: std.mem.Allocator, stream: std.net.Stream, paths: *const paths_mod.Paths) !void {
    const cfg = try loadConfig(alloc, paths);
    const themes_dir = try paths.themesDir(alloc);
    const found = try theme.all(alloc, themes_dir);
    const ThemeLite = struct {
        name: []const u8,
        label: []const u8,
        dark: bool,
        background: []const u8,
        surface: []const u8,
        foreground: []const u8,
        accent: []const u8,
        accent_alt: []const u8,
        danger: []const u8,
    };
    var list = std.ArrayList(ThemeLite).init(alloc);
    for (found) |t| try list.append(.{
        .name = t.name,
        .label = t.label,
        .dark = t.dark,
        .background = t.background,
        .surface = t.surface,
        .foreground = t.foreground,
        .accent = t.accent,
        .accent_alt = t.accent_alt,
        .danger = t.danger,
    });
    const cfg_path = try paths.configFile(alloc);
    const state = .{
        .version = version.string,
        .config = cfg,
        .themes = list.items,
        .paths = .{ .config = cfg_path, .config_dir = paths.config_dir, .runtime = paths.runtime_dir },
    };
    respondJson(alloc, stream, 200, state);
}

fn saveFromBody(alloc: std.mem.Allocator, stream: std.net.Stream, paths: *const paths_mod.Paths, body: []const u8) !void {
    const cfg = config.parse(alloc, body) catch {
        return respondJson(alloc, stream, 400, .{ .ok = false, .errors = [_][]const u8{"body is not valid Kairo config JSON"} });
    };
    const errs = try config.validate(alloc, cfg);
    if (errs.len > 0) {
        return respondJson(alloc, stream, 422, .{ .ok = false, .errors = errs });
    }
    const path = try paths.configFile(alloc);
    const result = try config.saveFile(alloc, path, cfg, .{});
    const themes_dir = try paths.themesDir(alloc);
    const artifacts = try theme.writeArtifacts(alloc, paths.config_dir, themes_dir, cfg);
    respondJson(alloc, stream, 200, .{
        .ok = true,
        .backup = result.backup_path orelse "",
        .created = result.created,
        .rofi = artifacts.rofi,
    });
}

fn applyTheme(alloc: std.mem.Allocator, stream: std.net.Stream, paths: *const paths_mod.Paths, name: []const u8) !void {
    const themes_dir = try paths.themesDir(alloc);
    const found = theme.find(alloc, themes_dir, name) catch {
        return respondJson(alloc, stream, 404, .{ .ok = false, .message = "unknown theme" });
    };
    const path = try paths.configFile(alloc);
    var cfg = try loadConfig(alloc, paths);
    theme.apply(&cfg, found);
    const errs = try config.validate(alloc, cfg);
    if (errs.len > 0) return respondJson(alloc, stream, 422, .{ .ok = false, .errors = errs });
    const result = try config.saveFile(alloc, path, cfg, .{});
    _ = try theme.writeArtifacts(alloc, paths.config_dir, themes_dir, cfg);
    respondJson(alloc, stream, 200, .{
        .ok = true,
        .backup = result.backup_path orelse "",
        .theme = found.label,
        .config = cfg,
    });
}

fn resetConfig(alloc: std.mem.Allocator, stream: std.net.Stream, paths: *const paths_mod.Paths) !void {
    const path = try paths.configFile(alloc);
    const result = try config.saveFile(alloc, path, config.Config{}, .{});
    const themes_dir = try paths.themesDir(alloc);
    _ = try theme.writeArtifacts(alloc, paths.config_dir, themes_dir, config.Config{});
    respondJson(alloc, stream, 200, .{ .ok = true, .backup = result.backup_path orelse "" });
}

fn reloadCompositor(alloc: std.mem.Allocator, stream: std.net.Stream, paths: *const paths_mod.Paths) !void {
    const socket = try paths.socketPath(alloc);
    var reached = true;
    if (ipc.request(alloc, socket, .{ .cmd = "reload" })) |res| {
        reached = res.ok;
    } else |_| {
        reached = false;
    }
    respondJson(alloc, stream, 200, .{ .ok = true, .compositor = reached });
}

fn sendStatic(alloc: std.mem.Allocator, stream: std.net.Stream, ui_dir: []const u8, target: []const u8) !void {
    for (static_files) |entry| {
        if (!std.mem.eql(u8, entry.path, target)) continue;
        const path = try std.fs.path.join(alloc, &.{ ui_dir, entry.file });
        const body = util.readFile(alloc, path, 1024 * 1024) catch {
            return respond(alloc, stream, 404, "text/plain; charset=utf-8", "ui asset missing\n", "");
        };
        return respond(alloc, stream, 200, entry.mime, body, "");
    }
    respond(alloc, stream, 404, "text/plain; charset=utf-8", "not found\n", "");
}
