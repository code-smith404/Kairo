//! kairo-compositor — a small wlroots compositor.
//!
//! Scope of this milestone: backend + renderer, outputs, xdg-shell toplevels,
//! keyboard focus, tiling driven by `kairo.layout`, per-workspace views, and a
//! control socket on the Wayland event loop.
//!
//! STATUS: work in progress. This file does not compile yet (wlroots 0.15
//! anonymous unions in wlr_xdg_surface / wlr_input_device are not reachable
//! through translate-c). It is excluded from the default build and from
//! `zig build test`; enabling `-Dcompositor-bin` will fail until that FFI is
//! finished. Do not treat the compositor as available.

const std = @import("std");
const kairo = @import("kairo");

const c = @cImport({
    @cDefine("WLR_USE_UNSTABLE", "1");
    @cInclude("wayland-server.h");
    @cInclude("wlr/backend.h");
    @cInclude("wlr/backend/headless.h");
    @cInclude("wlr/render/wlr_renderer.h");
    @cInclude("wlr/render/allocator.h");
    @cInclude("wlr/types/wlr_compositor.h");
    @cInclude("wlr/types/wlr_output.h");
    @cInclude("wlr/types/wlr_output_layout.h");
    @cInclude("wlr/types/wlr_xdg_shell.h");
    @cInclude("wlr/types/wlr_seat.h");
    @cInclude("wlr/types/wlr_keyboard.h");
    @cInclude("wlr/types/wlr_input_device.h");
    @cInclude("wlr/types/wlr_matrix.h");
    @cInclude("xkbcommon/xkbcommon.h");
    @cInclude("stdlib.h");
});

const Notify = *const fn ([*c]c.wl_listener, ?*anyopaque) callconv(.c) void;

// Provided by src/compositor/shim.c: C can reach the anonymous unions that
// translate-c flattens.
extern fn kairo_xdg_toplevel(surface: [*c]c.wlr_xdg_surface) ?*c.wlr_xdg_toplevel;
extern fn kairo_xdg_is_toplevel(surface: [*c]c.wlr_xdg_surface) bool;
extern fn kairo_device_keyboard(device: [*c]c.wlr_input_device) ?*c.wlr_keyboard;
extern fn kairo_output_layout_box(layout: *c.wlr_output_layout, x: *c_int, y: *c_int, width: *c_int, height: *c_int) bool;

/// wl_listener has no user-data field, so every listener lives inside a Ctx
/// and is recovered with container-of arithmetic in the callback.
const Ctx = struct {
    listener: c.wl_listener = undefined,
    server: *Server = undefined,
    view: ?*View = null,
    output: ?*c.wlr_output = null,
    keyboard: ?*c.wlr_keyboard = null,
    device: ?*c.wlr_input_device = null,
};

fn fromListener(listener: [*c]c.wl_listener) *Ctx {
    return @ptrFromInt(@intFromPtr(listener) - @offsetOf(Ctx, "listener"));
}

fn attach(ctx: *Ctx, signal: *c.wl_signal, func: Notify) void {
    ctx.listener.notify = func;
    c.wl_signal_add(signal, &ctx.listener);
}

const View = struct {
    xdg: *c.wlr_xdg_surface,
    workspace: usize = 0,
    x: i32 = 0,
    y: i32 = 0,
    w: i32 = 0,
    h: i32 = 0,
    mapped: bool = false,
    server: *Server = undefined,
    map_ctx: ?*Ctx = null,
    unmap_ctx: ?*Ctx = null,
    destroy_ctx: ?*Ctx = null,
};

const Server = struct {
    alloc: std.mem.Allocator,
    display: *c.wl_display = undefined,
    backend: *c.wlr_backend = undefined,
    renderer: *c.wlr_renderer = undefined,
    allocator: *c.wlr_allocator = undefined,
    compositor: *c.wlr_compositor = undefined,
    xdg_shell: *c.wlr_xdg_shell = undefined,
    seat: *c.wlr_seat = undefined,
    output_layout: *c.wlr_output_layout = undefined,

    views: std.ArrayList(*View),
    /// Allocates listener contexts that live until shutdown.
    lifetimes: std.heap.ArenaAllocator,
    focused: ?*View = null,
    workspace: usize = 0,
    layout: kairo.layout.State = .{},
    gaps: kairo.layout.Gaps = .{},
    config: kairo.config.Config = .{},
    running: bool = false,
    outputs: usize = 0,

    fn arrange(self: *Server) void {
        var bx: c_int = 0;
        var by: c_int = 0;
        var bw: c_int = 0;
        var bh: c_int = 0;
        if (!kairo_output_layout_box(self.output_layout, &bx, &by, &bw, &bh)) return;
        if (bw <= 0 or bh <= 0) return;
        const area = kairo.layout.Rect{ .x = bx, .y = by, .w = bw, .h = bh };

        var count: usize = 0;
        for (self.views.items) |view| {
            if (view.mapped and view.workspace == self.workspace) count += 1;
        }
        std.log.debug("arrange: workspace {d}, {d} tiled view(s) in {d}x{d}", .{ self.workspace, count, bw, bh });
        if (count == 0) return;

        const rects = kairo.layout.compute(self.alloc, self.layout, count, area, self.gaps) catch return;
        defer self.alloc.free(rects);

        var i: usize = 0;
        for (self.views.items) |view| {
            if (!view.mapped or view.workspace != self.workspace) continue;
            const rect = rects[i];
            i += 1;
            view.x = rect.x;
            view.y = rect.y;
            view.w = rect.w;
            view.h = rect.h;
            _ = c.wlr_xdg_toplevel_set_size(view.xdg, @intCast(rect.w), @intCast(rect.h));
        }
    }

    fn focus(self: *Server, view: ?*View) void {
        self.focused = view;
        const target = view orelse null;
        if (target) |v| {
            if (v.xdg.surface) |surface| {
                c.wlr_seat_keyboard_notify_enter(self.seat, surface, null, 0, null);
            }
        } else {
            c.wlr_seat_keyboard_notify_clear_focus(self.seat);
        }
    }

    fn cycleFocus(self: *Server, forward: bool) void {
        var visible = std.ArrayList(*View).init(self.alloc);
        defer visible.deinit();
        for (self.views.items) |v| {
            if (v.mapped and v.workspace == self.workspace) visible.append(v) catch return;
        }
        if (visible.items.len == 0) return;
        var index: usize = 0;
        if (self.focused) |f| {
            for (visible.items, 0..) |v, i| {
                if (v == f) index = i;
            }
        }
        const next = if (forward)
            (index + 1) % visible.items.len
        else
            (index + visible.items.len - 1) % visible.items.len;
        self.focus(visible.items[next]);
        self.arrange();
    }

    fn switchWorkspace(self: *Server, ws: usize) void {
        if (ws >= self.config.workspaces.count) return;
        self.workspace = ws;
        self.focused = null;
        self.arrange();
        // Focus the first mapped view on the new workspace.
        for (self.views.items) |v| {
            if (v.mapped and v.workspace == ws) {
                self.focus(v);
                break;
            }
        }
        std.log.info("workspace {d}", .{ws + 1});
    }

    fn closeFocused(self: *Server) void {
        const view = self.focused orelse return;
        if (kairo_xdg_toplevel(view.xdg) == null) return;
        c.wlr_xdg_toplevel_send_close(view.xdg);
    }

    fn spawn(self: *Server, command: []const u8) void {
        var child = std.process.Child.init(&.{ "/bin/sh", "-c", command }, self.alloc);
        child.stdin_behavior = .Ignore;
        child.stdout_behavior = .Ignore;
        child.stderr_behavior = .Ignore;
        child.spawn() catch |err| {
            std.log.warn("spawn '{s}' failed: {s}", .{ command, @errorName(err) });
            return;
        };
        std.log.info("spawned {s} (pid {d})", .{ command, child.id });
    }
};

// ---------- output ----------

fn onOutputFrame(listener: [*c]c.wl_listener, data: ?*anyopaque) callconv(.c) void {
    _ = data;
    const ctx = fromListener(listener);
    const output = ctx.output orelse return;
    renderOutput(ctx.server, output);
}

fn onNewOutput(listener: [*c]c.wl_listener, data: ?*anyopaque) callconv(.c) void {
    const output: *c.wlr_output = @ptrCast(@alignCast(data.?));
    const server = fromListener(listener).server;

    if (!c.wlr_output_init_render(output, server.allocator, server.renderer)) {
        std.log.err("output: cannot initialise renderer", .{});
        return;
    }
    if (output.*.width == 0) {
        std.log.warn("output has no mode", .{});
    }
    output.*.data = server;
    _ = c.wlr_output_layout_add_auto(server.output_layout, output);

    const frame = server.lifetimes.allocator().create(Ctx) catch return;
    frame.* = .{ .server = server, .output = output };
    attach(frame, &output.*.events.frame, onOutputFrame);

    server.outputs += 1;
    std.log.info("output {d}x{d}", .{ output.*.width, output.*.height });
}

// ---------- rendering ----------

const RenderCtx = struct {
    renderer: *c.wlr_renderer,
    width: i32,
    height: i32,
    offset_x: i32,
    offset_y: i32,
};

fn paintSurface(surface: [*c]c.wlr_surface, sx: c_int, sy: c_int, data: ?*anyopaque) callconv(.c) void {
    const ctx: *RenderCtx = @ptrCast(@alignCast(data.?));
    const texture = c.wlr_surface_get_texture(surface);
    if (texture == null) return;

    var matrix: [9]f32 = undefined;
    c.wlr_matrix_projection(&matrix, ctx.width, ctx.height, c.WL_OUTPUT_TRANSFORM_NORMAL);

    const fw: f32 = @floatFromInt(surface.*.current.width);
    const fh: f32 = @floatFromInt(surface.*.current.height);
    if (fw <= 0 or fh <= 0) return;

    const cx: f32 = @as(f32, @floatFromInt(ctx.offset_x + sx)) + fw / 2.0;
    const cy: f32 = @as(f32, @floatFromInt(ctx.offset_y + sy)) + fh / 2.0;
    c.wlr_matrix_translate(&matrix, cx, cy);
    c.wlr_matrix_scale(&matrix, fw, fh);

    _ = c.wlr_render_texture_with_matrix(ctx.renderer, texture, &matrix, 1.0);

    // wlroots dereferences this, so it must be a real timestamp.
    var now: c.timespec = undefined;
    _ = std.os.linux.clock_gettime(std.os.linux.CLOCK.MONOTONIC, @ptrCast(&now));
    c.wlr_surface_send_frame_done(surface, &now);
}

fn renderOutput(server: *Server, output: *c.wlr_output) void {
    var width: c_int = 0;
    var height: c_int = 0;
    c.wlr_output_effective_resolution(output, &width, &height);
    if (width <= 0 or height <= 0) return;

    var buffer_age: c_int = 0;
    if (!c.wlr_output_attach_render(output, &buffer_age)) return;

    c.wlr_renderer_begin(server.renderer, @intCast(width), @intCast(height));
    const bg = hexToFloats(server.config.appearance.background);
    c.wlr_renderer_clear(server.renderer, &bg);

    for (server.views.items) |view| {
        if (!view.mapped or view.workspace != server.workspace) continue;
        var ctx = RenderCtx{
            .renderer = server.renderer,
            .width = width,
            .height = height,
            .offset_x = view.x,
            .offset_y = view.y,
        };
        c.wlr_xdg_surface_for_each_surface(view.xdg, paintSurface, &ctx);
    }

    c.wlr_renderer_end(server.renderer);
    _ = c.wlr_output_commit(output);
}

fn hexToFloats(hex: []const u8) [4]f32 {
    if (hex.len != 7) return .{ 0.05, 0.07, 0.09, 1.0 };
    const r = std.fmt.parseInt(u8, hex[1..3], 16) catch 14;
    const g = std.fmt.parseInt(u8, hex[3..5], 16) catch 17;
    const b = std.fmt.parseInt(u8, hex[5..7], 16) catch 22;
    return .{
        @as(f32, @floatFromInt(r)) / 255.0,
        @as(f32, @floatFromInt(g)) / 255.0,
        @as(f32, @floatFromInt(b)) / 255.0,
        1.0,
    };
}

// ---------- xdg surfaces ----------

fn onViewMap(listener: [*c]c.wl_listener, data: ?*anyopaque) callconv(.c) void {
    _ = data;
    const ctx = fromListener(listener);
    const view = ctx.view orelse return;
    const server = ctx.server;
    std.log.debug("view mapped", .{});
    view.mapped = true;
    view.workspace = server.workspace;
    server.focus(view);
    server.arrange();
}

fn onViewUnmap(listener: [*c]c.wl_listener, data: ?*anyopaque) callconv(.c) void {
    _ = data;
    const ctx = fromListener(listener);
    const view = ctx.view orelse return;
    const server = ctx.server;
    view.mapped = false;
    if (server.focused == view) server.focused = null;
    server.arrange();
}

fn onViewDestroy(listener: [*c]c.wl_listener, data: ?*anyopaque) callconv(.c) void {
    _ = data;
    const ctx = fromListener(listener);
    const view = ctx.view orelse return;
    const server = ctx.server;
    if (server.focused == view) server.focused = null;
    for (server.views.items, 0..) |candidate, i| {
        if (candidate == view) {
            _ = server.views.orderedRemove(i);
            break;
        }
    }
    server.alloc.destroy(view);
    server.arrange();
}

fn onNewXdgSurface(listener: [*c]c.wl_listener, data: ?*anyopaque) callconv(.c) void {
    const xdg: *c.wlr_xdg_surface = @ptrCast(@alignCast(data.?));
    const server = fromListener(listener).server;
    if (!kairo_xdg_is_toplevel(xdg)) return;

    const view = server.alloc.create(View) catch return;
    view.* = .{ .xdg = xdg, .server = server };
    server.views.append(view) catch {
        server.alloc.destroy(view);
        return;
    };
    xdg.*.data = server;

    const map_ctx = server.lifetimes.allocator().create(Ctx) catch return;
    map_ctx.* = .{ .server = server, .view = view };
    view.map_ctx = map_ctx;
    attach(map_ctx, &xdg.*.events.map, onViewMap);

    const unmap_ctx = server.lifetimes.allocator().create(Ctx) catch return;
    unmap_ctx.* = .{ .server = server, .view = view };
    view.unmap_ctx = unmap_ctx;
    attach(unmap_ctx, &xdg.*.events.unmap, onViewUnmap);

    const destroy_ctx = server.lifetimes.allocator().create(Ctx) catch return;
    destroy_ctx.* = .{ .server = server, .view = view };
    view.destroy_ctx = destroy_ctx;
    attach(destroy_ctx, &xdg.*.events.destroy, onViewDestroy);

    // Give the client a usable starting size; tiling overrides it on map.
    _ = c.wlr_xdg_toplevel_set_size(xdg, 640, 480);
    _ = c.wlr_xdg_surface_schedule_configure(xdg);
    std.log.info("new toplevel", .{});
}

// ---------- input ----------

fn onNewInput(listener: [*c]c.wl_listener, data: ?*anyopaque) callconv(.c) void {
    const device: *c.wlr_input_device = @ptrCast(@alignCast(data.?));
    const server = fromListener(listener).server;

    if (device.*.type != c.WLR_INPUT_DEVICE_KEYBOARD) return;
    const keyboard: *c.wlr_keyboard = kairo_device_keyboard(device) orelse return;

    const ctx = c.xkb_context_new(c.XKB_CONTEXT_NO_FLAGS);
    defer c.xkb_context_unref(ctx);
    const keymap = c.xkb_keymap_new_from_names(ctx, null, c.XKB_KEYMAP_COMPILE_NO_FLAGS) orelse return;
    if (!c.wlr_keyboard_set_keymap(keyboard, keymap)) {
        std.log.warn("could not set keyboard keymap", .{});
    }
    c.xkb_keymap_unref(keymap);
    c.wlr_keyboard_set_repeat_info(keyboard, 25, 400);

    const kb_listener = server.lifetimes.allocator().create(Ctx) catch return;
    kb_listener.* = .{ .server = server, .keyboard = keyboard, .device = device };
    attach(kb_listener, &keyboard.*.events.key, onKey);

    c.wlr_seat_set_keyboard(server.seat, device);
    c.wlr_seat_set_capabilities(server.seat, c.WL_SEAT_CAPABILITY_KEYBOARD);
    std.log.info("keyboard added", .{});
}

fn onKey(listener: [*c]c.wl_listener, data: ?*anyopaque) callconv(.c) void {
    const ctx = fromListener(listener);
    const server = ctx.server;
    const keyboard = ctx.keyboard orelse return;
    const device = ctx.device orelse return;
    const event: *c.wlr_event_keyboard_key = @ptrCast(@alignCast(data.?));

    c.wlr_seat_set_keyboard(server.seat, device);

    if (event.*.state == c.WL_KEYBOARD_KEY_STATE_PRESSED) {
        const codepoint = event.*.keycode + 8;
        const sym = c.xkb_state_key_get_one_sym(keyboard.*.xkb_state, codepoint);
        if (handleBinding(server, keyboard, codepoint, sym)) return;
    }

    c.wlr_seat_keyboard_notify_key(server.seat, event.*.time_msec, event.*.keycode, event.*.state);
}

fn modifierActive(keyboard: *c.wlr_keyboard, name: [*:0]const u8) bool {
    return c.xkb_state_mod_name_is_active(keyboard.*.xkb_state, name, c.XKB_STATE_MODS_EFFECTIVE) > 0;
}

fn handleBinding(server: *Server, keyboard: *c.wlr_keyboard, code: u32, sym: u32) bool {
    const logo = modifierActive(keyboard, "Mod4");
    const ctrl = modifierActive(keyboard, "Control");
    const alt = modifierActive(keyboard, "Mod1");
    const shift = modifierActive(keyboard, "Shift");

    for (server.config.keys) |binding| {
        const normalized = kairo.keys.normalize(binding) catch continue;
        if (normalized.mods.logo != logo or normalized.mods.ctrl != ctrl) continue;
        if (normalized.mods.alt != alt or normalized.mods.shift != shift) continue;
        const matches = switch (normalized.key) {
            .code => |wanted| wanted == code,
            .name => |name| blk: {
                var name_buf: [64]u8 = undefined;
                if (name.len >= name_buf.len) break :blk false;
                const z = std.fmt.bufPrintZ(&name_buf, "{s}", .{name}) catch break :blk false;
                const wanted = c.xkb_keysym_from_name(z.ptr, c.XKB_KEYSYM_CASE_INSENSITIVE);
                break :blk wanted != c.XKB_KEY_NoSymbol and wanted == sym;
            },
        };
        if (!matches) continue;
        dispatch(server, normalized.action, normalized.arg);
        return true;
    }
    return false;
}

fn dispatch(server: *Server, action: kairo.keys.Action, arg: ?[]const u8) void {
    switch (action) {
        .close => server.closeFocused(),
        .spawn => if (arg) |command| server.spawn(command),
        .launcher => server.spawn(server.config.general.launcher),
        .quit => server.running = false,
        .workspace => if (arg) |a| {
            const index = std.fmt.parseInt(usize, a, 10) catch return;
            if (index >= 1) server.switchWorkspace(index - 1);
        },
        .move_to_workspace => if (arg) |a| {
            const index = std.fmt.parseInt(usize, a, 10) catch return;
            if (index >= 1) {
                if (server.focused) |view| {
                    view.workspace = index - 1;
                    server.focused = null;
                    server.arrange();
                }
            }
        },
        .toggle_layout => {
            server.layout.kind = server.layout.kind.next();
            server.arrange();
        },
        .set_layout => if (arg) |name| {
            if (kairo.layout.Kind.parse(name)) |kind| {
                server.layout.kind = kind;
                server.arrange();
            }
        },
        .focus_next => server.cycleFocus(true),
        .focus_prev => server.cycleFocus(false),
        .next_workspace => server.switchWorkspace((server.workspace + 1) % server.config.workspaces.count),
        .prev_workspace => server.switchWorkspace((server.workspace + server.config.workspaces.count - 1) % server.config.workspaces.count),
        .resize => if (arg) |a| {
            const delta = std.fmt.parseFloat(f32, a) catch return;
            server.layout.resizeMain(delta);
            server.arrange();
        },
        .toggle_gaps => {
            const zero = server.gaps.inner == 0;
            server.gaps.inner = if (zero) 8 else 0;
            server.gaps.outer = server.gaps.inner;
            server.arrange();
        },
        .reload => {
            // Reloading is handled by the settings service writing the file.
            std.log.info("reload requested", .{});
        },
        .fullscreen, .toggle_float, .toggle_bar, .screenshot, .lock, .move_next, .move_prev, .volume_up, .volume_down, .mute, .brightness_up, .brightness_down => {},
    }
}

// ---------- control socket ----------

const ipc_ctx = struct {
    var server: *Server = undefined;
    var listener_fd: std.posix.socket_t = -1;
    var path: []u8 = &.{};
};

fn onIpcReadable(fd: c_int, mask: u32, data: ?*anyopaque) callconv(.c) i32 {
    _ = mask;
    _ = data;
    const client = std.posix.accept(fd, null, null, 0) catch return 0;
    defer std.posix.close(client);

    var buf: [4096]u8 = undefined;
    const n = std.posix.read(client, &buf) catch return 0;
    if (n == 0) return 0;

    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var decoded = kairo.ipc.decodeRequest(a, buf[0..n]) catch {
        writeAll(client, "{\"ok\":false,\"message\":\"malformed request\"}\n");
        return 0;
    };
    defer decoded.deinit();
    const req = decoded.value;

    var message: []const u8 = "";
    var ok = true;
    if (std.mem.eql(u8, req.cmd, "ping")) {
        message = "pong";
    } else if (std.mem.eql(u8, req.cmd, "workspace")) {
        const index = std.fmt.parseInt(usize, req.arg orelse "", 10) catch 0;
        if (index >= 1 and index <= ipc_ctx.server.config.workspaces.count) {
            ipc_ctx.server.switchWorkspace(index - 1);
            message = "workspace switched";
        } else {
            ok = false;
            message = "workspace out of range";
        }
    } else if (std.mem.eql(u8, req.cmd, "layout")) {
        if (kairo.layout.Kind.parse(req.arg orelse "")) |kind| {
            ipc_ctx.server.layout.kind = kind;
            ipc_ctx.server.arrange();
            message = "layout set";
        } else {
            ok = false;
            message = "unknown layout";
        }
    } else if (std.mem.eql(u8, req.cmd, "state")) {
        const out = std.fmt.allocPrint(a, "workspace {d}, layout {s}, views {d}", .{
            ipc_ctx.server.workspace + 1,
            ipc_ctx.server.layout.kind.name(),
            ipc_ctx.server.views.items.len,
        }) catch "state";
        message = out;
    } else if (std.mem.eql(u8, req.cmd, "quit")) {
        ipc_ctx.server.running = false;
        c.wl_display_terminate(ipc_ctx.server.display);
        message = "quitting";
    } else {
        ok = false;
        message = "unknown command";
    }

    const response = kairo.ipc.encodeResponse(a, .{ .ok = ok, .message = message }) catch return 0;
    writeAll(client, response);
    return 0;
}

fn writeAll(fd: std.posix.socket_t, bytes: []const u8) void {
    var written: usize = 0;
    while (written < bytes.len) {
        const n = std.posix.write(fd, bytes[written..]) catch return;
        if (n == 0) return;
        written += n;
    }
}

fn startIpc(server: *Server, requested_default: []const u8) !void {
    var requested = requested_default;
    if (std.posix.getenv("KAIRO_SOCKET")) |override| {
        if (override.len > 0) requested = override;
    }
    if (requested.len >= 100) return error.SocketPathTooLong;
    std.fs.deleteFileAbsolute(requested) catch {};

    const sock = try std.posix.socket(std.posix.AF.UNIX, std.posix.SOCK.STREAM, 0);
    var addr = std.posix.sockaddr.un{ .family = std.posix.AF.UNIX, .path = undefined };
    @memset(&addr.path, 0);
    @memcpy(addr.path[0..requested.len], requested);

    try std.posix.bind(sock, @ptrCast(&addr), @sizeOf(std.posix.sockaddr.un));
    try std.posix.listen(sock, 8);

    ipc_ctx.server = server;
    ipc_ctx.listener_fd = sock;
    ipc_ctx.path = try server.alloc.dupe(u8, requested);

    const loop = c.wl_display_get_event_loop(server.display);
    _ = c.wl_event_loop_add_fd(loop, sock, c.WL_EVENT_READABLE, onIpcReadable, null);
    std.log.info("control socket {s}", .{requested});
}

// ---------- main ----------

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const alloc = gpa.allocator();

    const argv = try std.process.argsAlloc(alloc);
    defer std.process.argsFree(alloc, argv);

    var headless = false;
    var exit_after_ms: u64 = 0;
    var socket_path: []const u8 = "";
    var config_path: []const u8 = "";

    var i: usize = 1;
    while (i < argv.len) : (i += 1) {
        const arg = argv[i];
        if (std.mem.eql(u8, arg, "--headless")) {
            headless = true;
        } else if (std.mem.eql(u8, arg, "--exit-after") and i + 1 < argv.len) {
            exit_after_ms = std.fmt.parseInt(u64, argv[i + 1], 10) catch 0;
            i += 1;
        } else if (std.mem.eql(u8, arg, "--socket") and i + 1 < argv.len) {
            socket_path = argv[i + 1];
            i += 1;
        } else if (std.mem.eql(u8, arg, "--config") and i + 1 < argv.len) {
            config_path = argv[i + 1];
            i += 1;
        } else if (std.mem.eql(u8, arg, "--version")) {
            try std.io.getStdOut().writer().print("kairo-compositor {s}\n", .{kairo.version});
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

    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    const a = arena.allocator();
    const config = kairo.config.loadFile(a, if (config_path.len > 0) config_path else default_config) catch |err| switch (err) {
        error.FileNotFound => kairo.config.Config{},
        else => {
            std.log.err("cannot read config: {s}", .{@errorName(err)});
            return error.InvalidConfig;
        },
    };
    const errors = try kairo.config.validate(a, config);
    if (errors.len > 0) {
        for (errors) |message| std.log.err("config: {s}", .{message});
        return error.InvalidConfig;
    }

    var server = Server{
        .alloc = alloc,
        .views = std.ArrayList(*View).init(alloc),
        .lifetimes = std.heap.ArenaAllocator.init(alloc),
        .config = config,
        .running = true,
    };
    defer server.views.deinit();
    server.layout.kind = kairo.layout.Kind.parse(config.layout.default) orelse .tile;
    server.gaps = .{ .inner = config.layout.gaps_inner, .outer = config.layout.gaps_outer };

    ensureRuntimeDir(alloc) catch |err| {
        std.log.err("cannot prepare a runtime directory: {s}", .{@errorName(err)});
        return err;
    };

    server.display = c.wl_display_create() orelse return error.DisplayCreateFailed;
    if (headless) {
        _ = c.setenv("WLR_BACKENDS", "headless", 1);
        _ = c.setenv("WLR_RENDERER", "pixman", 1);
    }

    server.backend = c.wlr_backend_autocreate(server.display) orelse return error.BackendFailed;
    server.renderer = c.wlr_renderer_autocreate(server.backend) orelse return error.RendererFailed;
    server.allocator = c.wlr_allocator_autocreate(server.backend, server.renderer) orelse return error.AllocatorFailed;

    // wl_shm lets simple clients (and the test client) hand us buffers.
    if (!c.wlr_renderer_init_wl_shm(server.renderer, server.display)) {
        std.log.err("could not initialise wl_shm", .{});
    }
    server.compositor = c.wlr_compositor_create(server.display, server.renderer) orelse return error.CompositorFailed;

    server.output_layout = c.wlr_output_layout_create();
    server.xdg_shell = c.wlr_xdg_shell_create(server.display);
    server.seat = c.wlr_seat_create(server.display, "seat0");

    const new_output = arena.allocator().create(Ctx) catch return error.OutOfMemory;
    new_output.* = .{ .server = &server };
    attach(new_output, &server.backend.*.events.new_output, onNewOutput);

    const new_xdg = arena.allocator().create(Ctx) catch return error.OutOfMemory;
    new_xdg.* = .{ .server = &server };
    attach(new_xdg, &server.xdg_shell.*.events.new_surface, onNewXdgSurface);

    const new_input = arena.allocator().create(Ctx) catch return error.OutOfMemory;
    new_input.* = .{ .server = &server };
    attach(new_input, &server.backend.*.events.new_input, onNewInput);

    const requested_socket = if (socket_path.len > 0) socket_path else default_socket;
    try startIpc(&server, requested_socket);

    if (headless) {
        if (c.wlr_backend_is_headless(server.backend)) {
            const output = c.wlr_headless_add_output(server.backend, 1280, 720);
            if (output != null) {
                std.log.info("headless output {d}x{d}", .{ output.*.width, output.*.height });
            }
        }
    }

    if (!c.wlr_backend_start(server.backend)) return error.BackendStartFailed;

    const socket_c = c.wl_display_add_socket_auto(server.display);
    if (socket_c == null) return error.SocketFailed;
    const socket: [*:0]const u8 = @ptrCast(socket_c);
    std.log.info("wayland display {s}", .{std.mem.span(socket)});

    // Optional timed exit keeps the headless smoke test finite.
    if (exit_after_ms > 0) {
        const loop = c.wl_display_get_event_loop(server.display);
        const src = c.wl_event_loop_add_timer(loop, onTimerExit, &server);
        if (src != null) {
            _ = c.wl_event_source_timer_update(src, @intCast(exit_after_ms));
        }
    }

    try std.io.getStdOut().writer().print(
        "kairo-compositor ready\n  display: {s}\n  socket:  {s}\n",
        .{ std.mem.span(socket), ipc_ctx.path },
    );

    _ = c.wl_display_run(server.display);

    c.wl_display_destroy_clients(server.display);
    c.wl_display_destroy(server.display);
    std.posix.close(ipc_ctx.listener_fd);
    std.fs.deleteFileAbsolute(ipc_ctx.path) catch {};
    if (ipc_ctx.path.len > 0) server.alloc.free(ipc_ctx.path);
    ipc_ctx.path = &.{};
    server.lifetimes.deinit();
}

/// libwayland requires XDG_RUNTIME_DIR. Inside containers it is often set but
/// not writable by us, so fall back to a private directory we own.
fn ensureRuntimeDir(alloc: std.mem.Allocator) !void {
    if (std.posix.getenv("XDG_RUNTIME_DIR")) |dir| {
        if (dir.len > 0) {
            const probe = std.fs.path.join(alloc, &.{ dir, ".kairo-probe" }) catch null;
            if (probe) |path| {
                defer alloc.free(path);
                if (std.fs.cwd().createFile(path, .{ .truncate = true })) |file| {
                    file.close();
                    std.fs.cwd().deleteFile(path) catch {};
                    return;
                } else |_| {}
            }
        }
    }
    const uid = std.os.linux.getuid();
    const fallback = try std.fmt.allocPrint(alloc, "/tmp/kairo-runtime-{d}", .{uid});
    defer alloc.free(fallback);
    try std.fs.cwd().makePath(fallback);
    kairo.paths.chmodPath(fallback, 0o700);
    var buf: [std.fs.max_path_bytes]u8 = undefined;
    const z = try std.fmt.bufPrintZ(&buf, "{s}", .{fallback});
    _ = c.setenv("XDG_RUNTIME_DIR", z.ptr, 1);
    std.log.warn("using fallback runtime dir {s}", .{fallback});
}

fn onTimerExit(data: ?*anyopaque) callconv(.c) i32 {
    const server: *Server = @ptrCast(@alignCast(data.?));
    server.running = false;
    c.wl_display_terminate(server.display);
    return 0;
}
