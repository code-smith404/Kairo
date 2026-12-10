//! kairo-bar — the status bar, a separate layer-shell client.
//!
//! Deliberately its own process: if it crashes the session keeps running and
//! the compositor merely reclaims the reserved space. It draws with the
//! built-in 5x7 bitmap font (no fontconfig/cairo), reads its colours, height,
//! position and module list from `config.json`'s `bar` section, and refreshes
//! once per second: workspaces and focused title from the compositor's
//! control socket, clock from the local time, battery and network from /sys,
//! audio via wpctl when present.
//!
//! Untested on real hardware: like the compositor, this has only ever run on
//! the headless backend.

const std = @import("std");
const kairo = @import("kairo");
const canvas_mod = @import("canvas.zig");
const state_mod = @import("state.zig");

const c = @cImport({
    @cInclude("wayland-client.h");
    @cInclude("xdg-shell-client-protocol.h");
    @cInclude("wlr-layer-shell-unstable-v1-client-protocol.h");
});

const Canvas = canvas_mod.Canvas;
const Color = canvas_mod.Color;

const max_segments = 8;

const Bar = struct {
    alloc: std.mem.Allocator,
    globals: struct {
        compositor: ?*c.struct_wl_compositor = null,
        shm: ?*c.struct_wl_shm = null,
        layer_shell: ?*c.struct_zwlr_layer_shell_v1 = null,
        output: ?*c.struct_wl_output = null,
    } = .{},
    display: *c.struct_wl_display = undefined,
    surface: ?*c.struct_wl_surface = null,
    layer_surface: ?*c.struct_zwlr_layer_surface_v1 = null,
    buffer: ?*c.struct_wl_buffer = null,
    map: ?[]align(std.heap.page_size_min) u8 = null,
    map_fd: std.posix.fd_t = -1,
    width: u32 = 0,
    height: u32 = 30,
    configured: bool = false,
    running: bool = true,
    printed_first_state: bool = false,
    // Config-derived drawing parameters.
    background: Color = 0x12151c,
    foreground: Color = 0xe6e8ef,
    accent: Color = 0x7aa2f7,
    modules_left: []const []const u8 = &.{ "workspaces", "title" },
    modules_center: []const []const u8 = &.{"clock"},
    modules_right: []const []const u8 = &.{ "audio", "network", "battery", "tray" },
    clock_format: []const u8 = "%H:%M",
    battery_warn: u8 = 15,
    position: []const u8 = "top",
    workspace_count: u32 = 9,
    socket_path: []const u8 = "",
    // Cached per-tick state.
    last_workspace: u32 = 1,
    owned_title: []const u8 = &.{},
    last_seen_title: []const u8 = &.{},
    audio_percent: ?u8 = null,
    ticks: u32 = 0,

    fn ensureBuffer(self: *Bar, width: u32) !void {
        if (self.map != null and self.width == width) return;
        self.releaseBuffer();

        const stride = width * 4;
        const size = stride * self.height;
        const fd = try std.posix.memfd_create("kairo-bar", 0);
        errdefer std.posix.close(fd);
        try std.posix.ftruncate(fd, size);
        const map: []align(std.heap.page_size_min) u8 = try std.posix.mmap(null, size, std.posix.PROT.READ | std.posix.PROT.WRITE, .{ .TYPE = .SHARED }, fd, 0);

        const pool = c.wl_shm_create_pool(self.globals.shm, fd, @intCast(size));
        defer c.wl_shm_pool_destroy(pool);
        const buffer = c.wl_shm_pool_create_buffer(pool, 0, @intCast(width), @intCast(self.height), @intCast(stride), c.WL_SHM_FORMAT_XRGB8888);
        if (buffer == null) return error.BufferFailed;

        self.map = map;
        self.map_fd = fd;
        self.width = width;
        self.buffer = buffer;
    }

    fn releaseBuffer(self: *Bar) void {
        if (self.buffer) |buffer| c.wl_buffer_destroy(buffer);
        if (self.map) |map| std.posix.munmap(map);
        if (self.map_fd >= 0) std.posix.close(self.map_fd);
        self.buffer = null;
        self.map = null;
        self.map_fd = -1;
    }

    const Segment = struct {
        text: []const u8,
        color: Color,
    };

    /// One second of work: refresh cached state, redraw.
    fn tick(self: *Bar) void {
        self.ticks += 1;
        if (self.ticks % 5 == 1) {
            self.audio_percent = state_mod.readAudio(self.alloc);
        }
        if (self.configured) {
            // The compositor can reconfigure the bar (new output size).
            self.ensureBuffer(self.width) catch return;
            if (self.map != null) self.draw();
        }
    }

    fn draw(self: *Bar) void {
        const canvas = Canvas.init(self.width, self.height, std.mem.bytesAsSlice(u32, @as([]align(4) u8, @alignCast(self.map.?))));
        canvas.fill(self.background);
        const scale: u32 = 2;
        const text_y: i32 = @intCast((self.height - 7 * scale) / 2);

        const comp = self.fetchCompositorState();

        var left_buf: [256]u8 = undefined;
        var left = std.io.fixedBufferStream(&left_buf);
        const lw = left.writer();
        for (self.modules_left) |name| {
            if (std.mem.eql(u8, name, "workspaces")) {
                var ws_buf: [128]u8 = undefined;
                lw.writeAll(workspaceList(&ws_buf, comp.workspace, self.workspace_count)) catch break;
                lw.writeByte(' ') catch break;
            } else if (std.mem.eql(u8, name, "title")) {
                lw.writeAll(comp.focused_title) catch break;
                break; // the title is the last left module worth padding for
            }
        }

        var right_segs: [max_segments]Segment = undefined;
        var right_n: usize = 0;
        var scratch: [max_segments][32]u8 = undefined;
        for (self.modules_right) |name| {
            if (right_n >= max_segments) break;
            if (std.mem.eql(u8, name, "battery")) {
                const battery = state_mod.readBattery();
                if (!battery.present) continue;
                const suffix: []const u8 = if (battery.charging) "+" else if (battery.percent <= self.battery_warn) "!" else "";
                right_segs[right_n] = .{
                    .text = std.fmt.bufPrint(&scratch[right_n], "{d}%{s}", .{ battery.percent, suffix }) catch continue,
                    .color = if (battery.percent <= self.battery_warn and !battery.charging) 0xe06c75 else self.foreground,
                };
                right_n += 1;
            } else if (std.mem.eql(u8, name, "network")) {
                var net_buf: [64]u8 = undefined;
                const net = state_mod.readNetwork(&net_buf);
                if (!net.present) continue;
                right_segs[right_n] = .{
                    .text = if (net.up) "net up" else "net down",
                    .color = self.foreground,
                };
                right_n += 1;
            } else if (std.mem.eql(u8, name, "audio")) {
                const percent = self.audio_percent orelse continue;
                right_segs[right_n] = .{
                    .text = std.fmt.bufPrint(&scratch[right_n], "{d}%", .{percent}) catch continue,
                    .color = self.foreground,
                };
                right_n += 1;
            }
            // "tray" is not implemented yet and is silently skipped.
        }

        // Left block.
        var x: i32 = 8;
        canvas.text(left.getWritten(), x, text_y, self.foreground, scale);
        x += @intCast(Canvas.textWidth(left.getWritten(), scale) + 24);

        // Center block: the clock, in the accent colour.
        for (self.modules_center) |name| {
            if (!std.mem.eql(u8, name, "clock")) continue;
            var clock_buf: [32]u8 = undefined;
            const clock = state_mod.formatClock(&clock_buf, self.clock_format, std.time.timestamp());
            const cw: i32 = @intCast(Canvas.textWidth(clock, scale));
            canvas.text(clock, @divTrunc(@as(i32, @intCast(self.width)) - cw, 2), text_y, self.accent, scale);
        }

        // Right block, laid out back to front from the right edge.
        var rx: i32 = @as(i32, @intCast(self.width)) - 8;
        var i = right_n;
        while (i > 0) {
            i -= 1;
            const seg = right_segs[i];
            rx -= @intCast(Canvas.textWidth(seg.text, scale));
            canvas.text(seg.text, rx, text_y, seg.color, scale);
            rx -= 24;
        }

        c.wl_surface_damage_buffer(self.surface, 0, 0, @intCast(self.width), @intCast(self.height));
        c.wl_surface_attach(self.surface, self.buffer, 0, 0);
        _ = c.wl_surface_commit(self.surface);

        const title_changed = !std.mem.eql(u8, comp.focused_title, self.last_seen_title);
        if (!self.printed_first_state or comp.workspace != self.last_workspace or title_changed) {
            self.printed_first_state = true;
            self.last_workspace = comp.workspace;
            const copy: []const u8 = self.alloc.dupe(u8, comp.focused_title) catch comp.focused_title;
            if (self.last_seen_title.len > 0) self.alloc.free(self.last_seen_title);
            self.last_seen_title = copy;
            std.io.getStdOut().writer().print("kairo-bar: ws={d}/{d} title={s}\n", .{ comp.workspace, self.workspace_count, comp.focused_title }) catch {};
        }
    }

    /// Asks the compositor for state and keeps an owned copy of the focused
    /// title in `owned_title` (the IPC response buffer is freed on return).
    fn fetchCompositorState(self: *Bar) state_mod.CompositorState {
        const response = kairo.ipc.request(self.alloc, self.socket_path, .{ .cmd = "state" }) catch return .{};
        defer self.alloc.free(response.message);
        const parsed = state_mod.parseState(response.message) orelse return .{};
        const fresh = self.alloc.dupe(u8, parsed.focused_title) catch "";
        if (self.owned_title.len > 0) self.alloc.free(self.owned_title);
        self.owned_title = fresh;
        return .{ .workspace = parsed.workspace, .focused_title = fresh };
    }
};

/// "1 2 [3] 4 ..." with the active workspace bracketed.
fn workspaceList(buf: []u8, active: u32, count: u32) []const u8 {
    var out = std.io.fixedBufferStream(buf);
    const w = out.writer();
    for (0..count) |i| {
        const label: u32 = @intCast(i + 1);
        if (label == active) {
            w.print("[{d}]", .{label}) catch break;
        } else {
            w.print("{d}", .{label}) catch break;
        }
        if (i + 1 < count) w.writeByte(' ') catch break;
    }
    return out.getWritten();
}

// ---------- Wayland plumbing ----------

fn registryGlobal(data: ?*anyopaque, registry: ?*c.struct_wl_registry, name: u32, interface: [*c]const u8, version: u32) callconv(.c) void {
    const bar: *Bar = @ptrCast(@alignCast(data.?));
    const iface = std.mem.span(interface);
    if (std.mem.eql(u8, iface, "wl_compositor")) {
        bar.globals.compositor = @ptrCast(c.wl_registry_bind(registry, name, &c.wl_compositor_interface, @min(version, 4)));
    } else if (std.mem.eql(u8, iface, "wl_shm")) {
        bar.globals.shm = @ptrCast(c.wl_registry_bind(registry, name, &c.wl_shm_interface, 1));
    } else if (std.mem.eql(u8, iface, "zwlr_layer_shell_v1")) {
        bar.globals.layer_shell = @ptrCast(c.wl_registry_bind(registry, name, &c.zwlr_layer_shell_v1_interface, @min(version, 3)));
    } else if (std.mem.eql(u8, iface, "wl_output")) {
        if (bar.globals.output == null) {
            bar.globals.output = @ptrCast(c.wl_registry_bind(registry, name, &c.wl_output_interface, @min(version, 1)));
        }
    }
}

fn registryRemove(data: ?*anyopaque, registry: ?*c.struct_wl_registry, name: u32) callconv(.c) void {
    _ = data;
    _ = registry;
    _ = name;
}

fn layerConfigure(data: ?*anyopaque, layer_surface: ?*c.struct_zwlr_layer_surface_v1, serial: u32, width: u32, height: u32) callconv(.c) void {
    const bar: *Bar = @ptrCast(@alignCast(data.?));
    c.zwlr_layer_surface_v1_ack_configure(layer_surface, serial);
    if (width > 0) bar.width = width;
    if (height > 0) bar.height = height;
    bar.configured = true;
}

fn layerClosed(data: ?*anyopaque, layer_surface: ?*c.struct_zwlr_layer_surface_v1) callconv(.c) void {
    _ = layer_surface;
    const bar: *Bar = @ptrCast(@alignCast(data.?));
    bar.running = false;
}

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const alloc = gpa.allocator();

    var bar = Bar{ .alloc = alloc };
    var socket_override: []const u8 = "";
    var config_override: []const u8 = "";

    const argv = try std.process.argsAlloc(alloc);
    defer std.process.argsFree(alloc, argv);
    var i: usize = 1;
    while (i < argv.len) : (i += 1) {
        const arg = argv[i];
        if (std.mem.eql(u8, arg, "--socket") and i + 1 < argv.len) {
            socket_override = argv[i + 1];
            i += 1;
        } else if (std.mem.eql(u8, arg, "--config") and i + 1 < argv.len) {
            config_override = argv[i + 1];
            i += 1;
        } else if (std.mem.eql(u8, arg, "--version")) {
            try std.io.getStdOut().writer().print("kairo-bar {s}\n", .{kairo.version});
            return;
        }
    }

    var paths = try kairo.paths.resolve(alloc);
    defer paths.deinit();
    try kairo.paths.ensureRuntimeDirs(&paths);
    const default_config = try paths.configFile(alloc);
    defer alloc.free(default_config);
    const default_socket = try paths.socketPath(alloc);
    defer alloc.free(default_socket);
    bar.socket_path = if (socket_override.len > 0)
        socket_override
    else if (std.posix.getenv("KAIRO_SOCKET")) |env| blk: {
        if (env.len > 0) break :blk env;
        break :blk default_socket;
    } else default_socket;

    const config = kairo.config.loadFile(alloc, if (config_override.len > 0) config_override else default_config) catch kairo.config.Config{};
    if (config.bar.height >= 16 and config.bar.height <= 128) bar.height = @intCast(config.bar.height);
    bar.background = canvas_mod.hexColor(config.bar.background, bar.background);
    bar.foreground = canvas_mod.hexColor(config.bar.foreground, bar.foreground);
    bar.accent = canvas_mod.hexColor(config.appearance.accent, bar.accent);
    bar.clock_format = config.bar.clock_format;
    bar.battery_warn = config.bar.battery_warn;
    if (config.bar.modules_left.len > 0) bar.modules_left = config.bar.modules_left;
    if (config.bar.modules_center.len > 0) bar.modules_center = config.bar.modules_center;
    if (config.bar.modules_right.len > 0) bar.modules_right = config.bar.modules_right;
    if (config.bar.position.len > 0) bar.position = config.bar.position;
    bar.workspace_count = @max(1, config.workspaces.count);

    bar.display = c.wl_display_connect(null) orelse {
        std.io.getStdErr().writer().print("kairo-bar: cannot connect to a Wayland compositor\n", .{}) catch {};
        return error.NoWaylandDisplay;
    };

    const registry = c.wl_display_get_registry(bar.display);
    const registry_listener = c.wl_registry_listener{
        .global = registryGlobal,
        .global_remove = registryRemove,
    };
    _ = c.wl_registry_add_listener(registry, &registry_listener, &bar);
    _ = c.wl_display_roundtrip(bar.display);

    if (bar.globals.compositor == null or bar.globals.shm == null or bar.globals.layer_shell == null) {
        std.io.getStdErr().writer().print("kairo-bar: compositor does not advertise the needed globals (layer shell?)\n", .{}) catch {};
        return error.MissingGlobals;
    }

    bar.surface = c.wl_compositor_create_surface(bar.globals.compositor);
    const layer: u32 = if (std.mem.eql(u8, bar.position, "bottom"))
        c.ZWLR_LAYER_SHELL_V1_LAYER_BOTTOM
    else
        c.ZWLR_LAYER_SHELL_V1_LAYER_TOP;
    const edge: u32 = if (std.mem.eql(u8, bar.position, "bottom"))
        c.ZWLR_LAYER_SURFACE_V1_ANCHOR_BOTTOM
    else
        c.ZWLR_LAYER_SURFACE_V1_ANCHOR_TOP;
    bar.layer_surface = c.zwlr_layer_shell_v1_get_layer_surface(
        bar.globals.layer_shell,
        bar.surface,
        bar.globals.output,
        layer,
        "kairo-bar",
    );
    const layer_listener = c.zwlr_layer_surface_v1_listener{
        .configure = layerConfigure,
        .closed = layerClosed,
    };
    _ = c.zwlr_layer_surface_v1_add_listener(bar.layer_surface, &layer_listener, &bar);
    c.zwlr_layer_surface_v1_set_anchor(bar.layer_surface, edge | c.ZWLR_LAYER_SURFACE_V1_ANCHOR_LEFT | c.ZWLR_LAYER_SURFACE_V1_ANCHOR_RIGHT);
    c.zwlr_layer_surface_v1_set_exclusive_zone(bar.layer_surface, @intCast(bar.height));
    c.zwlr_layer_surface_v1_set_size(bar.layer_surface, 0, bar.height);
    _ = c.wl_surface_commit(bar.surface);
    _ = c.wl_display_roundtrip(bar.display);

    if (!bar.configured or bar.width == 0) {
        std.io.getStdErr().writer().print("kairo-bar: compositor never configured the bar surface\n", .{}) catch {};
        return error.NotConfigured;
    }

    try bar.ensureBuffer(bar.width);
    bar.draw();
    std.io.getStdOut().writer().print("kairo-bar: mapped {d}x{d}\n", .{ bar.width, bar.height }) catch {};

    // Event loop: one redraw per second, driven by the poll timeout, so the
    // bar wakes neither the compositor nor the CPU between seconds.
    const fd = c.wl_display_get_fd(bar.display);
    while (bar.running) {
        _ = c.wl_display_flush(bar.display);
        var fds = [_]std.posix.pollfd{.{ .fd = fd, .events = std.posix.POLL.IN, .revents = 0 }};
        const ready = std.posix.poll(&fds, 1000) catch break;
        if (ready > 0) {
            if (c.wl_display_dispatch(bar.display) < 0) break;
        }
        if (!bar.running) break;
        bar.tick();
    }

    bar.releaseBuffer();
    if (bar.layer_surface) |ls| c.zwlr_layer_surface_v1_destroy(ls);
    if (bar.surface) |surface| c.wl_surface_destroy(surface);
    c.wl_display_disconnect(bar.display);
}
