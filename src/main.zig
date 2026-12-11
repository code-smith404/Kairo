const std = @import("std");
const kairo = @import("kairo");

const Level = enum { ok, warn, fail };

const Check = struct { name: []const u8, level: Level, detail: []const u8 };

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const alloc = gpa.allocator();

    const argv = try std.process.argsAlloc(alloc);
    defer std.process.argsFree(alloc, argv);

    const code = run(alloc, argv[1..]) catch |err| {
        const stderr = std.io.getStdErr().writer();
        stderr.print("kairo: {s}\n", .{@errorName(err)}) catch {};
        if (err == error.InvalidConfig) {
            stderr.print("Run `kairo config validate` for details.\n", .{}) catch {};
        }
        std.process.exit(2);
    };
    if (code != 0) std.process.exit(code);
}

const Help =
    \\Kairo — lightweight Zig Wayland desktop
    \\
    \\Usage: kairo <command> [options]
    \\
    \\  session              Start the Kairo desktop session
    \\  doctor [--json]      Check the installation and environment
    \\  config <action>      path | show | defaults | validate | edit
    \\  theme <action>       list | apply <name> | sync | export rofi|gtk [path]
    \\  settings             Open the graphical settings manager
    \\  launcher             Start Rofi with the current Kairo theme
    \\  screenshot [file]    Capture the current output as a PNG
    \\  lock                 Not available yet (needs the compositor locker)
    \\  ctl <command> [arg]  Send a command to the running compositor
    \\  ipc-serve            Run a standalone control socket (testing)
    \\  info                 Show paths and version
    \\
    \\Config: ~/.config/kairo/config.json   Docs: `kairo help`
    \\
;

fn out() std.fs.File.Writer {
    return std.io.getStdOut().writer();
}

fn run(alloc: std.mem.Allocator, args: []const []const u8) !u8 {
    if (args.len == 0) {
        try out().writeAll(Help);
        return 0;
    }
    const cmd = args[0];
    const rest = args[1..];

    if (std.mem.eql(u8, cmd, "help") or std.mem.eql(u8, cmd, "--help") or std.mem.eql(u8, cmd, "-h")) {
        try out().writeAll(Help);
        return 0;
    }
    if (std.mem.eql(u8, cmd, "--version") or std.mem.eql(u8, cmd, "version")) {
        try out().print("kairo {s}\n", .{kairo.version});
        return 0;
    }
    if (std.mem.eql(u8, cmd, "info")) return cmdInfo(alloc);
    if (std.mem.eql(u8, cmd, "doctor")) return cmdDoctor(alloc, rest);
    if (std.mem.eql(u8, cmd, "config")) return cmdConfig(alloc, rest);
    if (std.mem.eql(u8, cmd, "theme")) return cmdTheme(alloc, rest);
    if (std.mem.eql(u8, cmd, "launcher")) return cmdLauncher(alloc);
    if (std.mem.eql(u8, cmd, "session")) return cmdSession(alloc, rest);
    if (std.mem.eql(u8, cmd, "ctl")) return cmdCtl(alloc, rest);
    if (std.mem.eql(u8, cmd, "ipc-serve")) return cmdIpcServe(alloc, rest);
    if (std.mem.eql(u8, cmd, "settings")) return cmdSettings(alloc, rest);
    if (std.mem.eql(u8, cmd, "screenshot")) {
        if (!@import("build_options").screenshot) {
            return cmdNotAvailable("screenshot", "this kairo build has no screenshot support (rebuild with -Dscreenshot-bin)");
        }
        return cmdScreenshot(alloc, rest);
    }
    if (std.mem.eql(u8, cmd, "lock")) return cmdNotAvailable("lock", "the compositor does not implement the session-lock protocol yet");

    std.io.getStdErr().writer().print("kairo: unknown command '{s}'\n\n{s}\n", .{ cmd, Help }) catch {};
    return 2;
}

fn cmdInfo(alloc: std.mem.Allocator) !u8 {
    var paths = try kairo.paths.resolve(alloc);
    defer paths.deinit();
    try kairo.paths.ensureRuntimeDirs(&paths);
    const cfg_path = try paths.configFile(alloc);
    defer alloc.free(cfg_path);
    const data = try kairo.paths.findDataDir(alloc);
    defer alloc.free(data);
    const w = out();
    try w.print("kairo {s}\n", .{kairo.version});
    try w.print("config:  {s}\n", .{cfg_path});
    try w.print("data:    {s}\n", .{data});
    try w.print("runtime: {s}\n", .{paths.runtime_dir});
    return 0;
}

fn cmdDoctor(alloc: std.mem.Allocator, args: []const []const u8) !u8 {
    const want_json = for (args) |a| {
        if (std.mem.eql(u8, a, "--json")) break true;
    } else false;

    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    const a = arena.allocator();

    var checks = std.ArrayList(Check).init(a);

    var paths = try kairo.paths.resolve(alloc);
    defer paths.deinit();
    kairo.paths.ensureRuntimeDirs(&paths) catch {};

    // Config
    const cfg_path = try paths.configFile(a);
    if (kairo.paths.exists(cfg_path)) {
        const cfg = kairo.config.loadFile(a, cfg_path) catch {
            try checks.append(.{ .name = "config", .level = .fail, .detail = "config.json is not valid JSON (a backup is kept on every save)" });
            return finishDoctor(a, want_json, checks.items);
        };
        const errs = try kairo.config.validate(a, cfg);
        if (errs.len == 0) {
            try checks.append(.{ .name = "config", .level = .ok, .detail = "valid" });
        } else {
            const detail = try std.fmt.allocPrint(a, "{d} issue(s); run `kairo config validate`", .{errs.len});
            try checks.append(.{ .name = "config", .level = .fail, .detail = detail });
        }
    } else {
        try checks.append(.{ .name = "config", .level = .warn, .detail = "not created yet; defaults will be used" });
    }

    // Writable config dir
    {
        const probe = try std.fs.path.join(a, &.{ paths.config_dir, ".write-test" });
        {
            var f = std.fs.cwd().createFile(probe, .{ .truncate = true }) catch {
                try checks.append(.{ .name = "config-writable", .level = .fail, .detail = paths.config_dir });
                return finishDoctor(a, want_json, checks.items);
            };
            f.close();
        }
        std.fs.cwd().deleteFile(probe) catch {};
        try checks.append(.{ .name = "config-writable", .level = .ok, .detail = paths.config_dir });
    }

    // Data directory and themes
    {
        const data = try kairo.paths.findDataDir(a);
        const themes = try kairo.theme.all(a, null);
        if (kairo.paths.exists(data)) {
            const detail = try std.fmt.allocPrint(a, "{s} ({d} themes)", .{ data, themes.len });
            try checks.append(.{ .name = "data", .level = .ok, .detail = detail });
        } else {
            try checks.append(.{ .name = "data", .level = .fail, .detail = "data directory missing; run scripts/install.sh" });
        }
    }

    // Session registration
    {
        const installed = "/usr/share/wayland-sessions/kairo.desktop";
        const local = try paths.dataFile(a, "session/kairo.desktop");
        if (kairo.paths.exists(installed) or kairo.paths.exists(local)) {
            try checks.append(.{ .name = "session", .level = .ok, .detail = "kairo.desktop present" });
        } else {
            try checks.append(.{ .name = "session", .level = .warn, .detail = "wayland session file not installed" });
        }
    }

    // Runtime environment
    if (std.posix.getenv("WAYLAND_DISPLAY")) |display| {
        const detail = try std.fmt.allocPrint(a, "{s}", .{display});
        try checks.append(.{ .name = "wayland", .level = .ok, .detail = detail });
    } else {
        try checks.append(.{ .name = "wayland", .level = .warn, .detail = "WAYLAND_DISPLAY is not set (normal outside a session)" });
    }
    if (std.posix.getenv("XDG_RUNTIME_DIR")) |_| {
        try checks.append(.{ .name = "runtime-dir", .level = .ok, .detail = paths.runtime_dir });
    } else {
        try checks.append(.{ .name = "runtime-dir", .level = .warn, .detail = "XDG_RUNTIME_DIR unset; using /tmp fallback" });
    }

    // Programs
    var env = try std.process.getEnvMap(a);
    const programs = [_]struct { name: []const u8, required: bool }{
        .{ .name = "rofi", .required = true },
        .{ .name = "kairo-compositor", .required = false },
        .{ .name = "foot", .required = false },
        .{ .name = "notify-send", .required = false },
        .{ .name = "grim", .required = false },
    };
    for (programs) |program| {
        if (findInPath(a, env.get("PATH") orelse "", program.name)) |found| {
            try checks.append(.{ .name = program.name, .level = .ok, .detail = found });
        } else {
            try checks.append(.{
                .name = program.name,
                .level = if (program.required) .warn else .warn,
                .detail = "not found in PATH",
            });
        }
    }
    env.deinit();

    return finishDoctor(a, want_json, checks.items);
}

fn finishDoctor(a: std.mem.Allocator, want_json: bool, checks: []const Check) !u8 {
    var fails: usize = 0;
    var warns: usize = 0;
    for (checks) |check| {
        switch (check.level) {
            .fail => fails += 1,
            .warn => warns += 1,
            .ok => {},
        }
    }
    const w = out();
    if (want_json) {
        var list = std.ArrayList(struct { name: []const u8, status: []const u8, detail: []const u8 }).init(a);
        for (checks) |check| try list.append(.{
            .name = check.name,
            .status = @tagName(check.level),
            .detail = check.detail,
        });
        const payload = .{ .ok = fails == 0, .failures = fails, .warnings = warns, .checks = list.items };
        try std.json.stringify(payload, .{ .whitespace = .indent_2 }, w);
        try w.writeByte('\n');
    } else {
        for (checks) |check| {
            const mark = switch (check.level) {
                .ok => "ok  ",
                .warn => "warn",
                .fail => "fail",
            };
            try w.print("[{s}] {s: <18} {s}\n", .{ mark, check.name, check.detail });
        }
        try w.print("\n{d} failure(s), {d} warning(s)\n", .{ fails, warns });
    }
    return if (fails > 0) 1 else 0;
}

fn findInPath(alloc: std.mem.Allocator, path_var: []const u8, name: []const u8) ?[]const u8 {
    var it = std.mem.tokenizeScalar(u8, path_var, ':');
    while (it.next()) |dir| {
        const candidate = std.fs.path.join(alloc, &.{ dir, name }) catch continue;
        if (kairo.paths.exists(candidate)) return candidate;
        alloc.free(candidate);
    }
    return null;
}

fn cmdConfig(alloc: std.mem.Allocator, args: []const []const u8) !u8 {
    var paths = try kairo.paths.resolve(alloc);
    defer paths.deinit();
    try kairo.paths.ensureRuntimeDirs(&paths);
    const path = try paths.configFile(alloc);
    defer alloc.free(path);
    const action = if (args.len > 0) args[0] else "show";

    if (std.mem.eql(u8, action, "path")) {
        try out().print("{s}\n", .{path});
        return 0;
    }
    if (std.mem.eql(u8, action, "show") or std.mem.eql(u8, action, "defaults")) {
        var arena = std.heap.ArenaAllocator.init(alloc);
        defer arena.deinit();
        const a = arena.allocator();
        const cfg = if (std.mem.eql(u8, action, "defaults"))
            kairo.config.Config{}
        else
            kairo.config.loadFile(a, path) catch |err| switch (err) {
                error.FileNotFound => kairo.config.Config{},
                else => return err,
            };
        const json = try kairo.config.toJson(a, cfg);
        try out().writeAll(json);
        return 0;
    }
    if (std.mem.eql(u8, action, "validate")) {
        var arena = std.heap.ArenaAllocator.init(alloc);
        defer arena.deinit();
        const a = arena.allocator();
        const cfg = kairo.config.loadFile(a, path) catch |err| {
            try out().print("cannot read config: {s}\n", .{@errorName(err)});
            return 1;
        };
        const errs = try kairo.config.validate(a, cfg);
        if (errs.len == 0) {
            try out().writeAll("config ok\n");
            return 0;
        }
        for (errs) |e| try out().print("- {s}\n", .{e});
        return 1;
    }
    if (std.mem.eql(u8, action, "edit")) {
        const editor = std.posix.getenv("VISUAL") orelse std.posix.getenv("EDITOR") orelse "nano";
        var child = std.process.Child.init(&.{ editor, path }, alloc);
        try child.spawn();
        _ = try child.wait();
        return 0;
    }
    try out().writeAll("usage: kairo config path|show|defaults|validate|edit\n");
    return 2;
}

fn cmdTheme(alloc: std.mem.Allocator, args: []const []const u8) !u8 {
    var paths = try kairo.paths.resolve(alloc);
    defer paths.deinit();
    const themes_dir = try paths.themesDir(alloc);
    defer alloc.free(themes_dir);
    const action = if (args.len > 0) args[0] else "list";

    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    const a = arena.allocator();

    if (std.mem.eql(u8, action, "list")) {
        const found = try kairo.theme.all(a, themes_dir);
        for (found) |theme| {
            try out().print("{s: <14} {s: <16} accent {s}\n", .{ theme.name, theme.label, theme.accent });
        }
        return 0;
    }
    if (std.mem.eql(u8, action, "apply")) {
        if (args.len < 2) {
            try out().writeAll("usage: kairo theme apply <name>\n");
            return 2;
        }
        const theme = kairo.theme.find(a, themes_dir, args[1]) catch {
            try out().print("unknown theme '{s}' (try `kairo theme list`)\n", .{args[1]});
            return 1;
        };
        const cfg_path = try paths.configFile(a);
        var cfg = kairo.config.loadFile(a, cfg_path) catch kairo.config.Config{};
        kairo.theme.apply(&cfg, theme);
        const errs = try kairo.config.validate(a, cfg);
        if (errs.len > 0) {
            for (errs) |e| try out().print("- {s}\n", .{e});
            return 1;
        }
        const result = try kairo.config.saveFile(a, cfg_path, cfg, .{});
        const artifacts = try writeThemeArtifacts(a, &paths, cfg);
        try out().print("theme set to {s}\n", .{theme.label});
        if (result.backup_path) |backup| try out().print("previous config backed up to {s}\n", .{backup});
        try out().print("rofi: {s}\ngtk:  {s}\n", .{ artifacts.rofi, artifacts.gtk });
        return 0;
    }
    if (std.mem.eql(u8, action, "sync")) {
        // Regenerate the Rofi and GTK palettes from the configuration as it is,
        // without changing which theme is selected.
        const cfg = kairo.config.loadFile(a, try paths.configFile(a)) catch kairo.config.Config{};
        const artifacts = try writeThemeArtifacts(a, &paths, cfg);
        try out().print("theme synced ({s})\n", .{cfg.appearance.theme});
        try out().print("rofi: {s}\ngtk:  {s}\n", .{ artifacts.rofi, artifacts.gtk });
        return 0;
    }
    if (std.mem.eql(u8, action, "export")) {
        if (args.len < 2) {
            try out().writeAll("usage: kairo theme export rofi|gtk [path]\n");
            return 2;
        }
        const cfg = kairo.config.loadFile(a, try paths.configFile(a)) catch kairo.config.Config{};
        const name = if (std.mem.eql(u8, cfg.appearance.theme, "")) "kairo-ink" else cfg.appearance.theme;
        const theme = try kairo.theme.find(a, themes_dir, name);
        const kind = args[1];
        const content = if (std.mem.eql(u8, kind, "rofi"))
            try kairo.theme.rofiRasi(a, theme, cfg)
        else if (std.mem.eql(u8, kind, "gtk"))
            try kairo.theme.gtkCss(a, theme, cfg)
        else {
            try out().writeAll("usage: kairo theme export rofi|gtk [path]\n");
            return 2;
        };
        if (args.len >= 3) {
            try kairo.util.writeAtomic(args[2], content);
        } else {
            try out().writeAll(content);
        }
        return 0;
    }
    if (std.mem.eql(u8, action, "palette")) {
        const name = if (args.len > 1) args[1] else "kairo-ink";
        const theme = try kairo.theme.find(a, themes_dir, name);
        try std.json.stringify(theme, .{ .whitespace = .indent_2 }, out());
        try out().writeByte('\n');
        return 0;
    }
    try out().writeAll("usage: kairo theme list|apply <name>|export rofi|gtk [path]|palette <name>\n");
    return 2;
}

const Artifacts = struct { rofi: []const u8, gtk: []const u8, dir: []const u8 };

fn writeThemeArtifacts(alloc: std.mem.Allocator, paths: *const kairo.paths.Paths, cfg: kairo.config.Config) !Artifacts {
    const theme = try kairo.theme.find(alloc, try paths.themesDir(alloc), cfg.appearance.theme);
    const dir = try std.fs.path.join(alloc, &.{ paths.config_dir, "theme" });
    try std.fs.cwd().makePath(dir);
    const rofi_path = try std.fs.path.join(alloc, &.{ dir, "rofi.rasi" });
    const gtk_path = try std.fs.path.join(alloc, &.{ dir, "gtk.css" });
    const rofi = try kairo.theme.rofiRasi(alloc, theme, cfg);
    const gtk = try kairo.theme.gtkCss(alloc, theme, cfg);
    try kairo.util.writeAtomic(rofi_path, rofi);
    try kairo.util.writeAtomic(gtk_path, gtk);
    return .{ .rofi = rofi_path, .gtk = gtk_path, .dir = dir };
}

fn cmdLauncher(alloc: std.mem.Allocator) !u8 {
    var paths = try kairo.paths.resolve(alloc);
    defer paths.deinit();
    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    const a = arena.allocator();
    const cfg = kairo.config.loadFile(a, try paths.configFile(a)) catch kairo.config.Config{};
    const artifacts = writeThemeArtifacts(a, &paths, cfg) catch |err| {
        try out().print("warning: could not write theme: {s}\n", .{@errorName(err)});
        return 1;
    };
    const argv = [_][]const u8{ "rofi", "-show", "drun", "-theme", artifacts.rofi, "-no-lazy-grab" };
    var child = std.process.Child.init(&argv, a);
    child.stdin_behavior = .Inherit;
    child.stdout_behavior = .Inherit;
    child.stderr_behavior = .Inherit;
    child.spawn() catch {
        try out().writeAll("rofi is not installed (pacman -S rofi)\n");
        return 1;
    };
    _ = try child.wait();
    return 0;
}

fn cmdSession(alloc: std.mem.Allocator, args: []const []const u8) !u8 {
    var dry_run = false;
    for (args) |arg| {
        if (std.mem.eql(u8, arg, "--dry-run")) dry_run = true;
    }
    var paths = try kairo.paths.resolve(alloc);
    defer paths.deinit();
    const data = try kairo.paths.findDataDir(alloc);
    defer alloc.free(data);
    if (dry_run) {
        const socket_path = try paths.socketPath(alloc);
        defer alloc.free(socket_path);
        try out().print("data dir: {s}\n", .{data});
        try out().print("socket:   {s}\n", .{socket_path});
        try out().print("available: kairo-settings (bar, notifications, locker: not built yet)\n", .{});
        const compositor = findInPath(alloc, std.posix.getenv("PATH") orelse "", "kairo-compositor");
        defer if (compositor) |path| alloc.free(path);
        try out().print("compositor on PATH: {s}\n", .{if (compositor != null) "yes" else "no"});
        try out().print("next: {s}\n", .{if (compositor != null) "kairo-compositor" else "build kairo-compositor (zig build -Dcompositor-bin)"});
        return 0;
    }
    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    const a = arena.allocator();
    const compositor = findInPath(a, std.posix.getenv("PATH") orelse "", "kairo-compositor") orelse {
        try out().writeAll(
            "kairo: kairo-compositor is not on PATH.\n\n" ++
                "The compositor is an opt-in build and is not a complete session yet\n" ++
                "(see ROADMAP.md). Build it with:\n\n" ++
                "  bash scripts/gen-protocols.sh /tmp/kairo-protocols\n" ++
                "  zig build -Dcompositor-bin\n\n" ++
                "  kairo settings --open   open the settings app\n" ++
                "  kairo doctor            check the installation\n",
        );
        return 1;
    };
    const argv = [_][]const u8{ compositor, "--config", try paths.configFile(a) };
    var child = std.process.Child.init(&argv, a);
    child.stdin_behavior = .Inherit;
    child.stdout_behavior = .Inherit;
    child.stderr_behavior = .Inherit;
    child.spawn() catch |err| {
        try out().print(
            "kairo: cannot start {s} ({s})\n\n" ++
                "The compositor could not be started.\n" ++
                "  Build it:   zig build -Dcompositor-bin\n" ++
                "  Or check:   kairo doctor\n",
            .{ compositor, @errorName(err) },
        );
        return 1;
    };
    const term = try child.wait();
    return switch (term) {
        .Exited => |code| @intCast(code),
        else => 1,
    };
}

fn cmdCtl(alloc: std.mem.Allocator, args: []const []const u8) !u8 {
    var paths = try kairo.paths.resolve(alloc);
    defer paths.deinit();
    var socket_override: ?[]const u8 = null;
    var positional = std.ArrayList([]const u8).init(alloc);
    defer positional.deinit();
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        if (std.mem.eql(u8, args[i], "--socket") and i + 1 < args.len) {
            socket_override = args[i + 1];
            i += 1;
        } else {
            try positional.append(args[i]);
        }
    }
    if (positional.items.len == 0) {
        try out().writeAll("usage: kairo ctl <command> [arg] [--socket PATH]\n");
        return 2;
    }
    const socket_path = socket_override orelse blk: {
        break :blk try paths.socketPath(alloc);
    };
    defer if (socket_override == null) alloc.free(socket_path);
    const req = kairo.ipc.Request{
        .cmd = positional.items[0],
        .arg = if (positional.items.len > 1) positional.items[1] else null,
    };
    const res = kairo.ipc.request(alloc, socket_path, req) catch |err| {
        try out().print("cannot reach compositor at {s}: {s}\n", .{ socket_path, @errorName(err) });
        return 1;
    };
    defer alloc.free(res.message);
    if (res.message.len > 0) try out().print("{s}\n", .{res.message});
    return if (res.ok) 0 else 1;
}

/// Commands that are advertised in the roadmap but cannot work against the
/// current compositor. Better to say so than to send a request it will reject.
fn cmdScreenshot(alloc: std.mem.Allocator, args: []const []const u8) !u8 {
    const path = if (args.len > 0) args[0] else blk: {
        const stamp = std.time.milliTimestamp();
        break :blk try std.fmt.allocPrint(alloc, "kairo-shot-{d}.png", .{stamp});
    };
    const screenshot = @import("screenshot.zig");
    const shot = try screenshot.capture(alloc, path);
    try out().print("saved {s} ({d}x{d}, {s})\n", .{ path, shot.width, shot.height, @tagName(shot.format) });
    return 0;
}

fn cmdNotAvailable(name: []const u8, reason: []const u8) !u8 {
    try out().print(
        "kairo: {s} is not available yet: {s}.\n\n" ++
            "The settings app, theming, layouts and the compositor's tiling and\n" ++
            "input already work; this feature is still on the roadmap (ROADMAP.md).\n",
        .{ name, reason },
    );
    return 1;
}

fn cmdIpcServe(alloc: std.mem.Allocator, args: []const []const u8) !u8 {
    var paths = try kairo.paths.resolve(alloc);
    defer paths.deinit();
    const default_socket = try paths.socketPath(alloc);
    defer alloc.free(default_socket);
    var socket_path: []const u8 = default_socket;
    var once = false;
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        if (std.mem.eql(u8, args[i], "--socket") and i + 1 < args.len) {
            socket_path = args[i + 1];
            i += 1;
        } else if (std.mem.eql(u8, args[i], "--once")) {
            once = true;
        }
    }
    var socket = kairo.ipc.Socket.open(alloc, socket_path) catch |err| {
        try out().print("cannot open {s}: {s}\n", .{ socket_path, @errorName(err) });
        return 1;
    };
    defer socket.close(alloc);
    try out().print("listening on {s}\n", .{socket.path});

    var workspace: u8 = 1;
    var layout_name: []const u8 = "tile";
    while (true) {
        const got = socket.readRequest(alloc) catch return 0;
        defer alloc.free(got.line);
        defer got.conn.stream.close();
        var decoded = kairo.ipc.decodeRequest(alloc, got.line) catch {
            kairo.ipc.reply(alloc, got.conn.stream, .{ .ok = false, .message = "malformed request" });
            if (once) break;
            continue;
        };
        defer decoded.deinit();
        const req = decoded.value;
        var message_buf: [256]u8 = undefined;
        var response = kairo.ipc.Response{ .ok = true, .message = "" };
        if (std.mem.eql(u8, req.cmd, "ping")) {
            response.message = "pong";
        } else if (std.mem.eql(u8, req.cmd, "workspace")) {
            const target = std.fmt.parseInt(u8, req.arg orelse "", 10) catch 0;
            if (target >= 1 and target <= 9) {
                workspace = target;
                response.message = std.fmt.bufPrint(&message_buf, "workspace {d}", .{workspace}) catch "";
            } else {
                response = .{ .ok = false, .message = "workspace must be 1..9" };
            }
        } else if (std.mem.eql(u8, req.cmd, "layout")) {
            if (req.arg) |name| {
                if (kairo.layout.Kind.parse(name) != null) {
                    layout_name = name;
                    response.message = name;
                } else response = .{ .ok = false, .message = "unknown layout" };
            } else response = .{ .ok = false, .message = "layout needs a name" };
        } else if (std.mem.eql(u8, req.cmd, "state")) {
            response.message = std.fmt.bufPrint(&message_buf, "{{\"workspace\":{d},\"layout\":\"{s}\"}}", .{ workspace, layout_name }) catch "";
        } else if (std.mem.eql(u8, req.cmd, "reload")) {
            response.message = "config reloaded";
        } else if (std.mem.eql(u8, req.cmd, "quit")) {
            response.message = "bye";
            kairo.ipc.reply(alloc, got.conn.stream, response);
            break;
        } else {
            response = .{ .ok = false, .message = "unknown command" };
        }
        kairo.ipc.reply(alloc, got.conn.stream, response);
        if (once) break;
    }
    return 0;
}

fn cmdSettings(alloc: std.mem.Allocator, args: []const []const u8) !u8 {
    return kairo.settings.run(alloc, args);
}
