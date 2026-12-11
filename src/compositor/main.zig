//! kairo-compositor — a small wlroots compositor.
//!
//! Scope of this milestone: backend + renderer, outputs, xdg-shell toplevels,
//! keyboard focus, tiling driven by `kairo.layout`, per-workspace views, a
//! control socket on the Wayland event loop, and layer-shell surfaces with
//! exclusive zones (what the bar needs).

const std = @import("std");
const kairo = @import("kairo");

const c = @cImport({
    @cDefine("WLR_USE_UNSTABLE", "1");
    @cInclude("wayland-server.h");
    @cInclude("wlr/backend.h");
    @cInclude("wlr/backend/headless.h");
    @cInclude("wlr/backend/multi.h");
    @cInclude("wlr/render/wlr_renderer.h");
    @cInclude("wlr/render/allocator.h");
    @cInclude("wlr/types/wlr_compositor.h");
    @cInclude("wlr/types/wlr_output.h");
    @cInclude("wlr/types/wlr_output_layout.h");
    @cInclude("wlr/types/wlr_xdg_shell.h");
    @cInclude("wlr/types/wlr_layer_shell_v1.h");
    @cInclude("wlr/types/wlr_screencopy_v1.h");
    @cInclude("wlr/types/wlr_seat.h");
    @cInclude("wlr/types/wlr_keyboard.h");
    @cInclude("wlr/types/wlr_input_device.h");
    @cInclude("wlr/types/wlr_matrix.h");
    @cInclude("wlr/types/wlr_cursor.h");
    @cInclude("wlr/types/wlr_xcursor_manager.h");
    @cInclude("wlr/types/wlr_pointer.h");
    @cInclude("wlr/types/wlr_surface.h");
    @cInclude("xkbcommon/xkbcommon.h");
    @cInclude("stdlib.h");
});

const Notify = *const fn ([*c]c.wl_listener, ?*anyopaque) callconv(.c) void;

// Provided by src/compositor/shim.c: C can reach the anonymous unions that
// translate-c flattens.
extern fn kairo_xdg_toplevel(surface: [*c]c.wlr_xdg_surface) ?*c.wlr_xdg_toplevel;
extern fn kairo_xdg_is_toplevel(surface: [*c]c.wlr_xdg_surface) bool;
extern fn kairo_xdg_app_id(surface: [*c]c.wlr_xdg_surface) ?[*:0]const u8;
extern fn kairo_xdg_title(surface: [*c]c.wlr_xdg_surface) ?[*:0]const u8;
extern fn kairo_device_keyboard(device: [*c]c.wlr_input_device) ?*c.wlr_keyboard;
extern fn kairo_output_layout_box(layout: *c.wlr_output_layout, x: *c_int, y: *c_int, width: *c_int, height: *c_int) bool;

/// wl_listener has no user-data field, so every listener lives inside a Ctx
/// and is recovered with container-of arithmetic in the callback.
const Ctx = struct {
    listener: c.wl_listener = undefined,
    server: *Server = undefined,
    view: ?*View = null,
    layer: ?*LayerSurface = null,
    popup: ?*Popup = null,
    output: ?*c.wlr_output = null,
    keyboard: ?*c.wlr_keyboard = null,
    device: ?*c.wlr_input_device = null,
    surface: ?*c.wlr_surface = null,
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
    /// Floating views keep their own geometry and sit above tiled ones.
    floating: bool = false,
    fullscreen: bool = false,
    server: *Server = undefined,
    map_ctx: ?*Ctx = null,
    unmap_ctx: ?*Ctx = null,
    destroy_ctx: ?*Ctx = null,
};

/// An active pointer move/resize grab on a floating view.
const GrabMode = enum { move, resize };

const Grab = struct {
    mode: GrabMode,
    view: *View,
    start_x: f64,
    start_y: f64,
    orig_x: i32,
    orig_y: i32,
    orig_w: i32,
    orig_h: i32,
};

/// A wlr-layer-shell surface (bar, notifications, ...). Geometry is decided by
/// the compositor from anchors, margins and desired size; exclusive zones of
/// mapped surfaces shrink the area left for tiling.
const LayerSurface = struct {
    ls: *c.wlr_layer_surface_v1,
    server: *Server = undefined,
    x: i32 = 0,
    y: i32 = 0,
    w: i32 = 0,
    h: i32 = 0,
    mapped: bool = false,
    map_ctx: ?*Ctx = null,
    unmap_ctx: ?*Ctx = null,
    destroy_ctx: ?*Ctx = null,
};

/// An xdg-shell popup (menu, tooltip, combo box list). Popups belong to the
/// view whose toplevel created them and are not tiled: their geometry comes
/// from the client's positioner.
const Popup = struct {
    xdg: *c.wlr_xdg_surface,
    view: *View,
    server: *Server = undefined,
    mapped: bool = false,
};

/// Everything the render loop paints for one surface, plus the frame-done tick.
fn paintAll(server: *Server, width: i32, height: i32, out_matrix: [9]f32) void {
    // Tiled windows first, then floating ones above them, fullscreen on top.
    var pass: usize = 0;
    while (pass < 3) : (pass += 1) {
        for (server.views.items) |view| {
            if (!view.mapped or view.workspace != server.workspace) continue;
            const wanted = switch (pass) {
                0 => !view.floating and !view.fullscreen,
                1 => view.floating and !view.fullscreen,
                else => view.fullscreen,
            };
            if (!wanted) continue;
            var ctx = RenderCtx{
                .renderer = server.renderer,
                .width = width,
                .height = height,
                .offset_x = view.x,
                .offset_y = view.y,
                .output_matrix = out_matrix,
            };
            c.wlr_xdg_surface_for_each_surface(view.xdg, paintSurface, &ctx);
        }
    }

    // Popups (menus, tooltips) belong to one view but must sit above every
    // toplevel, or a menu from a left-hand window would be covered by the
    // window beside it. wlroots iterates the popup tree and converts each
    // surface to the root xdg-surface's coordinates.
    for (server.views.items) |view| {
        if (!view.mapped or view.workspace != server.workspace) continue;
        var ctx = RenderCtx{
            .renderer = server.renderer,
            .width = width,
            .height = height,
            .offset_x = view.x,
            .offset_y = view.y,
            .output_matrix = out_matrix,
        };
        c.wlr_xdg_surface_for_each_popup_surface(view.xdg, paintSurface, &ctx);
    }

    // Layer surfaces draw above tiled windows. Layers of the same output are
    // painted in creation order; background-layer surfaces under windows are
    // not supported yet (nothing uses them).
    for (server.layers.items) |surf| {
        if (!surf.mapped) continue;
        var ctx = RenderCtx{
            .renderer = server.renderer,
            .width = width,
            .height = height,
            .offset_x = surf.x,
            .offset_y = surf.y,
            .output_matrix = out_matrix,
        };
        c.wlr_layer_surface_v1_for_each_surface(surf.ls, paintSurface, &ctx);
    }
}

/// Sends `frame_done` with a real timestamp to every currently painted
/// surface, without touching the framebuffer. Clients that asked for a frame
/// callback (which is how most toolkits pace themselves) are owed this tick
/// even when nothing changed, or they would stall waiting for a repaint that
/// will never come.
fn tickFrameDone(server: *Server) void {
    var tick = TickCtx{ .renderer = server.renderer };
    for (server.views.items) |view| {
        if (!view.mapped or view.workspace != server.workspace) continue;
        c.wlr_xdg_surface_for_each_surface(view.xdg, tickSurface, &tick);
        c.wlr_xdg_surface_for_each_popup_surface(view.xdg, tickSurface, &tick);
    }
    for (server.layers.items) |surf| {
        if (!surf.mapped) continue;
        c.wlr_layer_surface_v1_for_each_surface(surf.ls, tickSurface, &tick);
    }
}

const TickCtx = struct {
    renderer: *c.wlr_renderer,
};

fn tickSurface(surface: [*c]c.wlr_surface, sx: c_int, sy: c_int, data: ?*anyopaque) callconv(.c) void {
    _ = sx;
    _ = sy;
    _ = data;
    if (surface.*.current.width <= 0 or surface.*.current.height <= 0) return;
    var now: c.timespec = undefined;
    _ = std.os.linux.clock_gettime(std.os.linux.CLOCK.MONOTONIC, @ptrCast(&now));
    c.wlr_surface_send_frame_done(surface, &now);
}

const Server = struct {
    alloc: std.mem.Allocator,
    display: *c.wl_display = undefined,
    backend: *c.wlr_backend = undefined,
    renderer: *c.wlr_renderer = undefined,
    allocator: *c.wlr_allocator = undefined,
    compositor: *c.wlr_compositor = undefined,
    xdg_shell: *c.wlr_xdg_shell = undefined,
    layer_shell: *c.wlr_layer_shell_v1 = undefined,
    seat: *c.wlr_seat = undefined,
    output_layout: *c.wlr_output_layout = undefined,
    cursor: *c.wlr_cursor = undefined,
    cursor_mgr: *c.wlr_xcursor_manager = undefined,
    pointer_focus: ?*c.wlr_surface = null,
    pointer_view: ?*View = null,
    has_keyboard: bool = false,
    has_pointer: bool = false,

    views: std.ArrayList(*View),
    layers: std.ArrayList(*LayerSurface),
    popups: std.ArrayList(*Popup),
    /// Area left for tiling after mapped layer surfaces reserved their
    /// exclusive zones. Recomputed by arrangeLayers; equals the output box
    /// when no layer surface is mapped.
    usable: kairo.layout.Rect = .{ .x = 0, .y = 0, .w = 0, .h = 0 },
    /// Allocates listener contexts that live until shutdown.
    lifetimes: std.heap.ArenaAllocator,
    focused: ?*View = null,
    workspace: usize = 0,
    layout: kairo.layout.State = .{},
    gaps: kairo.layout.Gaps = .{},
    config: kairo.config.Config = .{},
    running: bool = false,
    outputs: usize = 0,
    first_output: ?*c.wlr_output = null,
    grab: ?Grab = null,
    keyboards: std.ArrayList(*c.wlr_keyboard),
    /// Set by the control socket to drive grab paths without a keyboard.
    synthetic_mods: bool = false,
    /// Something changed since the last composite, so the next output frame
    /// must actually repaint. Cleared after a successful paint. This is what
    /// keeps an idle session at 0% CPU: without it every frame event clears
    /// the output, re-uploads every client texture and page-flips an
    /// identical image, forever.
    render_dirty: bool = true,
    /// Frames actually composited since startup. Exposed over the control
    /// socket so idle behaviour is testable rather than asserted.
    frames_rendered: u64 = 0,

    /// Marks the next frame as needing a repaint and makes sure one is
    /// scheduled. Safe to call from any signal handler.
    fn markDirty(self: *Server) void {
        self.render_dirty = true;
        if (self.first_output) |output| c.wlr_output_schedule_frame(output);
    }

    fn arrange(self: *Server) void {
        var bx: c_int = 0;
        var by: c_int = 0;
        var bw: c_int = 0;
        var bh: c_int = 0;
        if (!kairo_output_layout_box(self.output_layout, &bx, &by, &bw, &bh)) return;
        if (bw <= 0 or bh <= 0) return;

        // Layer surfaces (bar etc.) configure themselves and claim exclusive
        // zones; what is left over is the tiling area.
        self.arrangeLayers(bx, by, bw, bh);
        const area = self.usable;
        if (area.w <= 0 or area.h <= 0) return;

        // Fullscreen views take the whole output and are tiled around nothing.
        for (self.views.items) |view| {
            if (!view.mapped or view.workspace != self.workspace or !view.fullscreen) continue;
            if (view.w != bw or view.h != bh or view.x != bx or view.y != by) self.markDirty();
            view.x = bx;
            view.y = by;
            view.w = bw;
            view.h = bh;
            _ = c.wlr_xdg_toplevel_set_size(view.xdg, @intCast(bw), @intCast(bh));
        }

        var count: usize = 0;
        for (self.views.items) |view| {
            if (view.mapped and view.workspace == self.workspace and !view.floating and !view.fullscreen) count += 1;
        }
        std.log.debug("arrange: workspace {d}, {d} tiled view(s) in {d}x{d}", .{ self.workspace, count, area.w, area.h });
        if (count > 0) {
            const rects = kairo.layout.compute(self.alloc, self.layout, count, area, self.gaps) catch return;
            defer self.alloc.free(rects);

            var i: usize = 0;
            for (self.views.items) |view| {
                if (!view.mapped or view.workspace != self.workspace) continue;
                if (view.floating or view.fullscreen) continue;
                const rect = rects[i];
                i += 1;
                if (view.w != rect.w or view.h != rect.h or view.x != rect.x or view.y != rect.y) {
                    self.markDirty();
                }
                view.x = rect.x;
                view.y = rect.y;
                view.w = rect.w;
                view.h = rect.h;
                _ = c.wlr_xdg_toplevel_set_size(view.xdg, @intCast(rect.w), @intCast(rect.h));
            }
        }
    }

    /// Puts a floating view at the centre of the usable area with a
    /// reasonable default size (or its current size if that is sane).
    fn centreFloating(self: *Server, view: *View) void {
        var bx: c_int = 0;
        var by: c_int = 0;
        var bw: c_int = 0;
        var bh: c_int = 0;
        if (!kairo_output_layout_box(self.output_layout, &bx, &by, &bw, &bh)) return;
        const w = if (view.w >= 200 and view.w < bw) view.w else 640;
        const h = if (view.h >= 150 and view.h < bh) view.h else 480;
        view.w = w;
        view.h = h;
        view.x = bx + @divTrunc(bw - w, 2);
        view.y = by + @divTrunc(bh - h, 2);
        self.markDirty();
        _ = c.wlr_xdg_toplevel_set_size(view.xdg, @intCast(w), @intCast(h));
    }

    fn toggleFloat(self: *Server) void {
        const view = self.focused orelse return;
        view.floating = !view.floating;
        if (view.floating) {
            self.centreFloating(view);
        }
        self.markDirty();
        self.arrange();
    }

    fn toggleFullscreen(self: *Server) void {
        const view = self.focused orelse return;
        view.fullscreen = !view.fullscreen;
        if (view.fullscreen) view.floating = false;
        self.markDirty();
        self.arrange();
    }

    /// Begins a pointer grab on a floating view. Called from the real button
    /// path (with a modifier held) and from the control socket for tests.
    fn beginGrab(self: *Server, view: *View, mode: GrabMode) void {
        self.grab = .{
            .mode = mode,
            .view = view,
            .start_x = self.cursor.*.x,
            .start_y = self.cursor.*.y,
            .orig_x = view.x,
            .orig_y = view.y,
            .orig_w = view.w,
            .orig_h = view.h,
        };
    }

    /// Applies pointer movement to an active grab. Returns false when no
    /// grab is active.
    fn applyGrab(self: *Server) bool {
        const grab = &(self.grab orelse return false);
        const dx: i32 = @intFromFloat(self.cursor.*.x - grab.start_x);
        const dy: i32 = @intFromFloat(self.cursor.*.y - grab.start_y);
        switch (grab.mode) {
            .move => {
                grab.view.x = grab.orig_x + dx;
                grab.view.y = grab.orig_y + dy;
            },
            .resize => {
                grab.view.w = @max(120, grab.orig_w + dx);
                grab.view.h = @max(90, grab.orig_h + dy);
                _ = c.wlr_xdg_toplevel_set_size(grab.view.xdg, @intCast(grab.view.w), @intCast(grab.view.h));
            },
        }
        self.markDirty();
        return true;
    }

    /// Positions and sizes every known layer surface and recomputes the
    /// exclusive-zone reservations of mapped ones into `usable`.
    fn arrangeLayers(self: *Server, bx: i32, by: i32, bw: i32, bh: i32) void {
        const top_anchor: u32 = c.ZWLR_LAYER_SURFACE_V1_ANCHOR_TOP;
        const bottom_anchor: u32 = c.ZWLR_LAYER_SURFACE_V1_ANCHOR_BOTTOM;
        const left_anchor: u32 = c.ZWLR_LAYER_SURFACE_V1_ANCHOR_LEFT;
        const right_anchor: u32 = c.ZWLR_LAYER_SURFACE_V1_ANCHOR_RIGHT;

        var reserve_top: i32 = 0;
        var reserve_bottom: i32 = 0;
        var reserve_left: i32 = 0;
        var reserve_right: i32 = 0;

        for (self.layers.items) |surf| {
            const ls = surf.ls;
            const state = ls.*.current;
            const anchor = state.anchor;
            const margin_top: i32 = @intCast(state.margin.top);
            const margin_bottom: i32 = @intCast(state.margin.bottom);
            const margin_left: i32 = @intCast(state.margin.left);
            const margin_right: i32 = @intCast(state.margin.right);
            const spans_x = anchor & left_anchor != 0 and anchor & right_anchor != 0;
            const spans_y = anchor & top_anchor != 0 and anchor & bottom_anchor != 0;

            var w: i32 = @intCast(state.desired_width);
            if (spans_x) w = bw - margin_left - margin_right;
            if (w <= 0) w = bw;
            var h: i32 = @intCast(state.desired_height);
            if (spans_y) h = bh - margin_top - margin_bottom;
            if (h <= 0) h = 1;

            var x: i32 = bx + @divTrunc(bw - w, 2);
            if (anchor & left_anchor != 0 and !spans_x) x = bx + margin_left;
            if (anchor & right_anchor != 0 and !spans_x) x = bx + bw - w - margin_right;
            var y: i32 = by + @divTrunc(bh - h, 2);
            if (anchor & top_anchor != 0 and !spans_y) y = by + margin_top;
            if (anchor & bottom_anchor != 0 and !spans_y) y = by + bh - h - margin_bottom;

            surf.x = x;
            surf.y = y;
            surf.w = w;
            surf.h = h;
            if (surf.mapped) self.markDirty();
            _ = c.wlr_layer_surface_v1_configure(ls, @intCast(w), @intCast(h));

            // Exclusive zones reserve space once the surface is actually up;
            // a surface anchored to both opposite edges reserves nothing.
            if (surf.mapped and state.exclusive_zone > 0) {
                const zone: i32 = state.exclusive_zone;
                if (anchor & top_anchor != 0 and !spans_y) reserve_top = @max(reserve_top, zone + margin_top);
                if (anchor & bottom_anchor != 0 and !spans_y) reserve_bottom = @max(reserve_bottom, zone + margin_bottom);
                if (anchor & left_anchor != 0 and !spans_x) reserve_left = @max(reserve_left, zone + margin_left);
                if (anchor & right_anchor != 0 and !spans_x) reserve_right = @max(reserve_right, zone + margin_right);
            }
        }

        self.usable = .{
            .x = bx + reserve_left,
            .y = by + reserve_top,
            .w = bw - reserve_left - reserve_right,
            .h = bh - reserve_top - reserve_bottom,
        };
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
        self.markDirty();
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

    /// Moves the cursor and re-routes hover state. Used by the control socket
    /// (scripting, and the headless smoke test, which has no real device).
    fn warpPointer(self: *Server, x: f64, y: f64) void {
        _ = c.wlr_cursor_warp(self.cursor, null, x, y);
        var now: c.timespec = undefined;
        _ = std.os.linux.clock_gettime(std.os.linux.CLOCK.MONOTONIC, @ptrCast(&now));
        const ms: u32 = @intCast(@max(0, now.tv_sec) * 1000 + @divTrunc(now.tv_nsec, 1_000_000));
        pointerMotion(self, ms);
    }

    /// Synthesises a left press/release at the current pointer position so the
    /// click-to-focus path can be exercised without hardware.
    fn clickPointer(self: *Server) void {
        var now: c.timespec = undefined;
        _ = std.os.linux.clock_gettime(std.os.linux.CLOCK.MONOTONIC, @ptrCast(&now));
        const ms: u32 = @intCast(@max(0, now.tv_sec) * 1000 + @divTrunc(now.tv_nsec, 1_000_000));
        const hit = hitTest(self, self.cursor.*.x, self.cursor.*.y);
        const inside_popup = hit != null and isPopupSurface(hit.?.surface);
        if (!inside_popup and self.popups.items.len > 0) dismissPopups(self);
        if (hit) |h| self.focus(h.view);
        _ = c.wlr_seat_pointer_notify_button(self.seat, ms, 0x110, c.WLR_BUTTON_PRESSED);
        _ = c.wlr_seat_pointer_notify_button(self.seat, ms, 0x110, c.WLR_BUTTON_RELEASED);
        c.wlr_seat_pointer_notify_frame(self.seat);
    }

    /// Moves the focused window one position up or down in tiling order.
    fn moveFocused(self: *Server, forward: bool) void {
        const view = self.focused orelse return;
        for (self.views.items, 0..) |candidate, i| {
            if (candidate != view) continue;
            if (forward) {
                if (i + 1 >= self.views.items.len) return;
                std.mem.swap(*View, &self.views.items[i], &self.views.items[i + 1]);
            } else {
                if (i == 0) return;
                std.mem.swap(*View, &self.views.items[i], &self.views.items[i - 1]);
            }
            self.arrange();
            return;
        }
    }

    fn appId(self: *Server, view: ?*View) []const u8 {
        _ = self;
        return appIdOf(view);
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
    const server = ctx.server;
    const output = ctx.output orelse return;

    // `needs_frame` is wlroots telling us somebody is waiting on a
    // committed buffer right now (screencopy sets it via
    // wlr_output_schedule_frame; so do output mode changes). Honour it even
    // when nothing visibly changed, or `kairo screenshot` on an idle screen
    // would wait forever for a frame that never arrives.
    const frame_requested = output.*.needs_frame;
    if (!server.render_dirty and !frame_requested) {
        tickFrameDone(server);
        return;
    }
    server.render_dirty = false;
    renderOutput(server, output);
}

fn onNewOutput(listener: [*c]c.wl_listener, data: ?*anyopaque) callconv(.c) void {
    const output: *c.wlr_output = @ptrCast(@alignCast(data.?));
    const server = fromListener(listener).server;

    if (!c.wlr_output_init_render(output, server.allocator, server.renderer)) {
        std.log.err("output: cannot initialise renderer", .{});
        return;
    }
    // DRM outputs start disabled with no mode; the headless backend pre-enables
    // its outputs, so this branch is DRM-only in practice. Without it the output
    // stays 0x0, never publishes a wl_output global and tiling falls back to a
    // guessed 640x480.
    if (output.*.width == 0) {
        if (c.wlr_output_preferred_mode(output)) |mode| {
            c.wlr_output_set_mode(output, mode);
            c.wlr_output_enable(output, true);
            if (!c.wlr_output_commit(output)) {
                std.log.err("output: could not apply the preferred mode", .{});
                return;
            }
            std.log.info("output mode {d}x{d}@{d}mHz", .{ mode.*.width, mode.*.height, mode.*.refresh });
        } else {
            std.log.warn("output has no mode and no preferred mode", .{});
        }
    }
    output.*.data = server;
    _ = c.wlr_output_layout_add_auto(server.output_layout, output);

    const frame = server.lifetimes.allocator().create(Ctx) catch return;
    frame.* = .{ .server = server, .output = output };
    attach(frame, &output.*.events.frame, onOutputFrame);

    _ = c.wlr_xcursor_manager_load(server.cursor_mgr, output.*.scale);
    if (server.first_output == null) server.first_output = output;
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
    /// The output's transform matrix (wlr_output::transform_matrix). Client
    /// surfaces must be projected with wlr_matrix_project_box against it:
    /// composing projection+translate+scale by hand applies the scale in
    /// device space, so the window lands outside the framebuffer and nothing
    /// is drawn. Verified by sampling screenshot pixels.
    output_matrix: [9]f32 = .{ 1, 0, 0, 0, 1, 0, 0, 0, 1 },
};

fn paintSurface(surface: [*c]c.wlr_surface, sx: c_int, sy: c_int, data: ?*anyopaque) callconv(.c) void {
    const ctx: *RenderCtx = @ptrCast(@alignCast(data.?));
    const texture = c.wlr_surface_get_texture(surface);
    if (texture == null) return;

    const fw: i32 = surface.*.current.width;
    const fh: i32 = surface.*.current.height;
    if (fw <= 0 or fh <= 0) return;

    const box = c.wlr_box{
        .x = ctx.offset_x + sx,
        .y = ctx.offset_y + sy,
        .width = fw,
        .height = fh,
    };
    var matrix: [9]f32 = undefined;
    c.wlr_matrix_project_box(&matrix, &box, c.WL_OUTPUT_TRANSFORM_NORMAL, 0, &ctx.output_matrix);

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
    const out_matrix = output.*.transform_matrix;
    const bg = hexToFloats(server.config.appearance.background);
    c.wlr_renderer_clear(server.renderer, &bg);

    paintAll(server, width, height, out_matrix);

    c.wlr_renderer_end(server.renderer);
    if (c.wlr_output_commit(output)) {
        server.frames_rendered += 1;
    } else {
        // Nothing was displayed; repaint on the next frame instead of
        // believing the screen is up to date.
        server.render_dirty = true;
    }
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

    // Window rules decide the initial floating/fullscreen/workspace state.
    if (kairo.rules.resolve(server.config.rules, appIdOf(view), titleOf(view))) |rule| {
        if (rule.workspace) |w| {
            if (w >= 1 and w <= server.config.workspaces.count) view.workspace = w - 1;
        }
        if (rule.float) {
            view.floating = true;
            server.centreFloating(view);
        }
        if (rule.fullscreen) view.fullscreen = true;
    }

    server.focus(view);
    server.markDirty();
    server.arrange();
}

fn onViewUnmap(listener: [*c]c.wl_listener, data: ?*anyopaque) callconv(.c) void {
    _ = data;
    const ctx = fromListener(listener);
    const view = ctx.view orelse return;
    const server = ctx.server;
    view.mapped = false;
    if (server.focused == view) server.focused = null;
    server.markDirty();
    server.arrange();
}

fn onViewDestroy(listener: [*c]c.wl_listener, data: ?*anyopaque) callconv(.c) void {
    _ = data;
    const ctx = fromListener(listener);
    const view = ctx.view orelse return;
    const server = ctx.server;
    if (server.focused == view) server.focused = null;
    const was_mapped = view.mapped;
    for (server.views.items, 0..) |candidate, i| {
        if (candidate == view) {
            _ = server.views.orderedRemove(i);
            break;
        }
    }
    server.alloc.destroy(view);
    if (was_mapped) server.markDirty();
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

    const popup_ctx = server.lifetimes.allocator().create(Ctx) catch return;
    popup_ctx.* = .{ .server = server, .view = view };
    attach(popup_ctx, &xdg.*.events.new_popup, onNewPopup);

    // Repaint when the client changes its pixels (see onSurfaceContentCommit).
    if (xdg.*.surface) |surface| {
        const content_ctx = server.lifetimes.allocator().create(Ctx) catch return;
        content_ctx.* = .{ .server = server, .view = view, .surface = surface };
        attach(content_ctx, &surface.*.events.commit, onSurfaceContentCommit);
    }

    // Give the client a usable starting size; tiling overrides it on map.
    _ = c.wlr_xdg_toplevel_set_size(xdg, 640, 480);
    _ = c.wlr_xdg_surface_schedule_configure(xdg);
    std.log.info("new toplevel", .{});
}

/// A client asked to show a popup (menu, tooltip) from one of its surfaces.
/// Popups are not tiled and never take focus; they are anchored to their
/// parent and painted above the ordinary windows.
fn onNewPopup(listener: [*c]c.wl_listener, data: ?*anyopaque) callconv(.c) void {
    const ctx = fromListener(listener);
    const server = ctx.server;
    const view = ctx.view orelse return;
    const xdg_popup: *c.wlr_xdg_popup = @ptrCast(@alignCast(data.?));
    const xdg = xdg_popup.base;

    const popup = server.alloc.create(Popup) catch return;
    popup.* = .{ .xdg = xdg, .view = view, .server = server };
    server.popups.append(popup) catch {
        server.alloc.destroy(popup);
        return;
    };

    // Keep the popup on screen: the box is the output in the root toplevel's
    // surface coordinates.
    var width: c_int = 0;
    var height: c_int = 0;
    if (server.first_output) |output| c.wlr_output_effective_resolution(output, &width, &height);
    if (width > 0 and height > 0) {
        const box = c.wlr_box{
            .x = -view.x,
            .y = -view.y,
            .width = width,
            .height = height,
        };
        c.wlr_xdg_popup_unconstrain_from_box(xdg_popup, &box);
    }

    const destroy_ctx = server.lifetimes.allocator().create(Ctx) catch return;
    destroy_ctx.* = .{ .server = server, .view = view, .popup = popup };
    attach(destroy_ctx, &xdg.*.events.destroy, onPopupDestroy);

    if (xdg.*.surface) |surface| {
        const commit_ctx = server.lifetimes.allocator().create(Ctx) catch return;
        commit_ctx.* = .{ .server = server, .view = view, .popup = popup };
        attach(commit_ctx, &surface.*.events.commit, onPopupCommit);
    }

    // Submenus are popups created from this popup's own xdg surface.
    const nested_ctx = server.lifetimes.allocator().create(Ctx) catch return;
    nested_ctx.* = .{ .server = server, .view = view };
    attach(nested_ctx, &xdg.*.events.new_popup, onNewPopup);

    // Without a configure the client has no size and never attaches a buffer,
    // so the menu stays invisible. wlroots expects the compositor to ask for it.
    _ = c.wlr_xdg_surface_schedule_configure(xdg);
    std.log.info("new popup for view {s}", .{titleOf(view)});
}

/// Popups need a configure before their first buffer; after that the client
/// owns the geometry and wlroots tracks mapping for us.
fn onPopupCommit(listener: [*c]c.wl_listener, data: ?*anyopaque) callconv(.c) void {
    _ = data;
    const ctx = fromListener(listener);
    const popup = ctx.popup orelse return;
    const was_mapped = popup.mapped;
    if (popup.xdg.*.mapped) {
        popup.mapped = true;
        if (!was_mapped) ctx.server.markDirty();
        // An already-open menu redrawing itself must repaint too.
        const committed = popup.xdg.surface.*.current.committed;
        const relevant: u32 = c.WLR_SURFACE_STATE_BUFFER | c.WLR_SURFACE_STATE_BUFFER_DAMAGE | c.WLR_SURFACE_STATE_SURFACE_DAMAGE;
        if (committed & relevant != 0) ctx.server.markDirty();
        return;
    }
    if (!popup.mapped) _ = c.wlr_xdg_surface_schedule_configure(popup.xdg);
}

fn onPopupDestroy(listener: [*c]c.wl_listener, data: ?*anyopaque) callconv(.c) void {
    _ = data;
    const ctx = fromListener(listener);
    const popup = ctx.popup orelse return;
    const server = ctx.server;
    const was_mapped = popup.mapped;
    for (server.popups.items, 0..) |candidate, i| {
        if (candidate == popup) {
            _ = server.popups.orderedRemove(i);
            break;
        }
    }
    server.alloc.destroy(popup);
    if (was_mapped) server.markDirty();
    std.log.info("popup destroyed", .{});
}

/// Closes every open popup, as clicking outside a menu should.
fn dismissPopups(server: *Server) void {
    var i = server.popups.items.len;
    while (i > 0) {
        i -= 1;
        c.wlr_xdg_popup_destroy(server.popups.items[i].xdg);
    }
}

/// True when the surface belongs to an xdg popup rather than a toplevel.
fn isPopupSurface(surface: *c.wlr_surface) bool {
    if (!c.wlr_surface_is_xdg_surface(surface)) return false;
    const xdg = c.wlr_xdg_surface_from_wlr_surface(surface) orelse return false;
    return xdg.*.role == c.WLR_XDG_SURFACE_ROLE_POPUP;
}

/// A client committed new pixels (a new buffer, or damage over the existing
/// one) on a toplevel or layer surface. Without this listener the screen only
/// repaints on compositor-side events, so a client redrawing in place would
/// never appear until something else happened to trigger a frame. Only the
/// flag is set here; the repaint itself happens on the next output frame, and
/// while several commits queue up they coalesce into one composite. Note the
/// popup surfaces are covered by onPopupCommit instead.
fn onSurfaceContentCommit(listener: [*c]c.wl_listener, data: ?*anyopaque) callconv(.c) void {
    _ = data;
    const ctx = fromListener(listener);
    const surface: *c.wlr_surface = @ptrCast(@alignCast(ctx.surface orelse return));
    const committed = surface.*.current.committed;
    const relevant: u32 = c.WLR_SURFACE_STATE_BUFFER | c.WLR_SURFACE_STATE_BUFFER_DAMAGE | c.WLR_SURFACE_STATE_SURFACE_DAMAGE;
    if (committed & relevant != 0) ctx.server.markDirty();
}

fn appIdOf(view: ?*View) []const u8 {
    const v = view orelse return "none";
    const id = kairo_xdg_app_id(v.xdg) orelse return "unknown";
    return std.mem.span(id);
}

/// Focused window title for the bar; falls back to the app id when the
/// client has not set one.
fn titleOf(view: ?*View) []const u8 {
    const v = view orelse return "-";
    if (kairo_xdg_title(v.xdg)) |title| {
        const spanned = std.mem.span(title);
        if (spanned.len > 0) return spanned;
    }
    return appIdOf(view);
}

// ---------- layer-shell surfaces ----------

fn onLayerMap(listener: [*c]c.wl_listener, data: ?*anyopaque) callconv(.c) void {
    _ = data;
    const ctx = fromListener(listener);
    const surf = ctx.layer orelse return;
    const server = ctx.server;
    surf.mapped = true;
    std.log.info("layer surface mapped ({s})", .{surf.ls.*.namespace});
    // Its exclusive zone now changes the area left for tiling.
    server.markDirty();
    server.arrange();
}

fn onLayerUnmap(listener: [*c]c.wl_listener, data: ?*anyopaque) callconv(.c) void {
    _ = data;
    const ctx = fromListener(listener);
    const surf = ctx.layer orelse return;
    surf.mapped = false;
    ctx.server.markDirty();
    ctx.server.arrange();
}

fn onLayerDestroy(listener: [*c]c.wl_listener, data: ?*anyopaque) callconv(.c) void {
    _ = data;
    const ctx = fromListener(listener);
    const surf = ctx.layer orelse return;
    const server = ctx.server;
    const was_mapped = surf.mapped;
    surf.mapped = false;
    for (server.layers.items, 0..) |candidate, i| {
        if (candidate == surf) {
            _ = server.layers.orderedRemove(i);
            break;
        }
    }
    server.alloc.destroy(surf);
    if (was_mapped) server.markDirty();
    server.arrange();
}

fn onNewLayerSurface(listener: [*c]c.wl_listener, data: ?*anyopaque) callconv(.c) void {
    const ls: *c.wlr_layer_surface_v1 = @ptrCast(@alignCast(data.?));
    const server = fromListener(listener).server;

    // The protocol allows a client not to pick an output; the surface belongs
    // to whatever output arrived first.
    if (ls.*.output == null) ls.*.output = server.first_output;

    const surf = server.alloc.create(LayerSurface) catch return;
    surf.* = .{ .ls = ls, .server = server };
    server.layers.append(surf) catch {
        server.alloc.destroy(surf);
        return;
    };
    ls.*.data = server;

    const map_ctx = server.lifetimes.allocator().create(Ctx) catch return;
    map_ctx.* = .{ .server = server, .layer = surf };
    surf.map_ctx = map_ctx;
    attach(map_ctx, &ls.*.events.map, onLayerMap);

    const unmap_ctx = server.lifetimes.allocator().create(Ctx) catch return;
    unmap_ctx.* = .{ .server = server, .layer = surf };
    surf.unmap_ctx = unmap_ctx;
    attach(unmap_ctx, &ls.*.events.unmap, onLayerUnmap);

    const destroy_ctx = server.lifetimes.allocator().create(Ctx) catch return;
    destroy_ctx.* = .{ .server = server, .layer = surf };
    surf.destroy_ctx = destroy_ctx;
    attach(destroy_ctx, &ls.*.events.destroy, onLayerDestroy);

    // Repaint when the client changes its pixels (e.g. the bar's clock).
    if (ls.*.surface) |surface| {
        const content_ctx = server.lifetimes.allocator().create(Ctx) catch return;
        content_ctx.* = .{ .server = server, .layer = surf, .surface = surface };
        attach(content_ctx, &surface.*.events.commit, onSurfaceContentCommit);
    }

    // Size and position the surface now so the client can map; re-run when it
    // maps (exclusive zone) or the layout changes.
    var bx: c_int = 0;
    var by: c_int = 0;
    var bw: c_int = 0;
    var bh: c_int = 0;
    if (kairo_output_layout_box(server.output_layout, &bx, &by, &bw, &bh)) {
        server.arrangeLayers(bx, by, bw, bh);
    }
    std.log.info("new layer surface ({s})", .{ls.*.namespace});
}

// ---------- pointer ----------

const Hit = struct {
    view: *View,
    surface: *c.wlr_surface,
    sx: f64,
    sy: f64,
};

/// Topmost mapped view on the active workspace under layout coordinates.
/// Fullscreen views sit above floating ones, which sit above tiled ones.
fn hitTest(server: *Server, x: f64, y: f64) ?Hit {
    var pass: usize = 0;
    while (pass < 3) : (pass += 1) {
        var i = server.views.items.len;
        while (i > 0) {
            i -= 1;
            const view = server.views.items[i];
            if (!view.mapped or view.workspace != server.workspace) continue;
            const wanted = switch (pass) {
                0 => view.fullscreen,
                1 => view.floating and !view.fullscreen,
                else => !view.floating and !view.fullscreen,
            };
            if (!wanted) continue;
            const vx: f64 = @floatFromInt(view.x);
            const vy: f64 = @floatFromInt(view.y);

            // A menu may hang outside its window, so test the popup tree before
            // the window box.
            var px: f64 = 0;
            var py: f64 = 0;
            if (c.wlr_xdg_surface_popup_surface_at(view.xdg, x - vx, y - vy, &px, &py)) |popup_surface| {
                return .{ .view = view, .surface = popup_surface, .sx = px, .sy = py };
            }

            if (x < vx or y < vy) continue;
            const vw: f64 = @floatFromInt(view.w);
            const vh: f64 = @floatFromInt(view.h);
            if (x >= vx + vw or y >= vy + vh) continue;

            var sub_x: f64 = 0;
            var sub_y: f64 = 0;
            const surface = c.wlr_xdg_surface_surface_at(view.xdg, x - vx, y - vy, &sub_x, &sub_y);
            if (surface == null) continue;
            return .{ .view = view, .surface = surface, .sx = sub_x, .sy = sub_y };
        }
    }
    return null;
}

/// Updates pointer focus and forwards the motion to the client under it.
fn pointerMotion(server: *Server, time_msec: u32) void {
    if (server.grab) |_| {
        // While grabbing, the dragged view follows the cursor.
        _ = server.applyGrab();
        return;
    }
    const hit = hitTest(server, server.cursor.*.x, server.cursor.*.y);
    server.pointer_view = if (hit) |h| h.view else null;
    if (hit) |h| {
        if (server.pointer_focus != h.surface) {
            c.wlr_seat_pointer_notify_enter(server.seat, h.surface, h.sx, h.sy);
            server.pointer_focus = h.surface;
        }
        c.wlr_seat_pointer_notify_motion(server.seat, time_msec, h.sx, h.sy);
    } else {
        if (server.pointer_focus != null) {
            c.wlr_seat_pointer_clear_focus(server.seat);
            server.pointer_focus = null;
        }
    }
    c.wlr_seat_pointer_notify_frame(server.seat);
}

fn onCursorMotion(listener: [*c]c.wl_listener, data: ?*anyopaque) callconv(.c) void {
    const server = fromListener(listener).server;
    const event: *c.wlr_event_pointer_motion = @ptrCast(@alignCast(data.?));
    c.wlr_cursor_move(server.cursor, event.*.device, event.*.delta_x, event.*.delta_y);
    pointerMotion(server, event.*.time_msec);
}

fn onCursorMotionAbsolute(listener: [*c]c.wl_listener, data: ?*anyopaque) callconv(.c) void {
    const server = fromListener(listener).server;
    const event: *c.wlr_event_pointer_motion_absolute = @ptrCast(@alignCast(data.?));
    c.wlr_cursor_warp_absolute(server.cursor, event.*.device, event.*.x, event.*.y);
    pointerMotion(server, event.*.time_msec);
}

fn onCursorButton(listener: [*c]c.wl_listener, data: ?*anyopaque) callconv(.c) void {
    const server = fromListener(listener).server;
    const event: *c.wlr_event_pointer_button = @ptrCast(@alignCast(data.?));

    if (event.*.state == c.WLR_BUTTON_PRESSED) {
        // A click that lands outside an open menu dismisses it, as the xdg-shell
        // contract expects; the popup_done event tells the client why.
        const hit_here = hitTest(server, server.cursor.*.x, server.cursor.*.y);
        const inside_popup = hit_here != null and isPopupSurface(hit_here.?.surface);
        if (!inside_popup and server.popups.items.len > 0) dismissPopups(server);
        if (server.grab == null) {
            if (hitTest(server, server.cursor.*.x, server.cursor.*.y)) |hit| {
                if (server.focused != hit.view) server.focus(hit.view);
                // Modifier + button on a floating view starts a move (left)
                // or resize (right) grab.
                if (hit.view.floating and grabModifierHeld(server)) {
                    const right_button: u32 = 0x111; // BTN_RIGHT
                    server.beginGrab(hit.view, if (event.*.button == right_button) .resize else .move);
                }
            }
        }
    } else if (server.grab != null) {
        // Any button release ends the grab.
        server.grab = null;
    }
    _ = c.wlr_seat_pointer_notify_button(server.seat, event.*.time_msec, event.*.button, event.*.state);
    c.wlr_seat_pointer_notify_frame(server.seat);
}

/// True when a move/resize modifier is held on any keyboard. The headless
/// smoke test has no keyboard device, so control-socket-driven grabs set
/// synthetic_mods instead.
fn grabModifierHeld(server: *Server) bool {
    if (server.synthetic_mods) return true;
    for (server.keyboards.items) |keyboard| {
        if (modifierActive(keyboard, "Mod1") or modifierActive(keyboard, "Mod4")) return true;
    }
    return false;
}

fn onCursorAxis(listener: [*c]c.wl_listener, data: ?*anyopaque) callconv(.c) void {
    const server = fromListener(listener).server;
    const event: *c.wlr_event_pointer_axis = @ptrCast(@alignCast(data.?));
    c.wlr_seat_pointer_notify_axis(server.seat, event.*.time_msec, event.*.orientation, event.*.delta, event.*.delta_discrete, event.*.source);
    c.wlr_seat_pointer_notify_frame(server.seat);
}

fn onCursorFrame(listener: [*c]c.wl_listener, data: ?*anyopaque) callconv(.c) void {
    _ = data;
    const server = fromListener(listener).server;
    c.wlr_seat_pointer_notify_frame(server.seat);
}

// ---------- input ----------

fn onNewInput(listener: [*c]c.wl_listener, data: ?*anyopaque) callconv(.c) void {
    const device: *c.wlr_input_device = @ptrCast(@alignCast(data.?));
    const server = fromListener(listener).server;

    if (device.*.type == c.WLR_INPUT_DEVICE_POINTER) {
        c.wlr_cursor_attach_input_device(server.cursor, device);
        server.has_pointer = true;
        updateSeatCapabilities(server, device);
        std.log.info("pointer added", .{});
        return;
    }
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
    server.keyboards.append(keyboard) catch {};
    server.has_keyboard = true;
    updateSeatCapabilities(server, device);
    std.log.info("keyboard added", .{});
}

/// Devices come and go, so capabilities are recomputed rather than replaced.
fn updateSeatCapabilities(server: *Server, device: *c.wlr_input_device) void {
    var caps: u32 = 0;
    if (server.has_keyboard) caps |= c.WL_SEAT_CAPABILITY_KEYBOARD;
    if (server.has_pointer) caps |= c.WL_SEAT_CAPABILITY_POINTER;
    c.wlr_seat_set_capabilities(server.seat, caps);
    // wl_seat needs the last device to advertise itself properly.
    _ = device;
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
        .move_next => server.moveFocused(true),
        .move_prev => server.moveFocused(false),
        .toggle_float => server.toggleFloat(),
        .fullscreen => server.toggleFullscreen(),
        // Recognised bindings whose feature is not built yet: say so once
        // instead of appearing to do nothing.
        .toggle_bar, .screenshot, .lock, .volume_up, .volume_down, .mute, .brightness_up, .brightness_down => {
            std.log.warn("binding action '{s}' is not implemented yet", .{@tagName(action)});
        },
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
    } else if (std.mem.eql(u8, req.cmd, "pointer")) {
        const arg = req.arg orelse "";
        const comma = std.mem.indexOfScalar(u8, arg, ',') orelse {
            writeAll(client, "{\"ok\":false,\"message\":\"expected x,y\"}\n");
            return 0;
        };
        const x = std.fmt.parseFloat(f64, arg[0..comma]) catch {
            writeAll(client, "{\"ok\":false,\"message\":\"bad x\"}\n");
            return 0;
        };
        const y = std.fmt.parseFloat(f64, arg[comma + 1 ..]) catch {
            writeAll(client, "{\"ok\":false,\"message\":\"bad y\"}\n");
            return 0;
        };
        ipc_ctx.server.warpPointer(x, y);
        message = "pointer moved";
    } else if (std.mem.eql(u8, req.cmd, "pointer-state")) {
        message = std.fmt.allocPrint(a, "hovered {s}", .{ipc_ctx.server.appId(ipc_ctx.server.pointer_view)}) catch "hovered ?";
    } else if (std.mem.eql(u8, req.cmd, "move")) {
        const direction = req.arg orelse "next";
        if (std.mem.eql(u8, direction, "next")) {
            ipc_ctx.server.moveFocused(true);
            message = "moved next";
        } else if (std.mem.eql(u8, direction, "prev")) {
            ipc_ctx.server.moveFocused(false);
            message = "moved prev";
        } else {
            ok = false;
            message = "expected next or prev";
        }
    } else if (std.mem.eql(u8, req.cmd, "click")) {
        ipc_ctx.server.clickPointer();
        message = "clicked";
    } else if (std.mem.eql(u8, req.cmd, "float")) {
        ipc_ctx.server.toggleFloat();
        message = "float toggled";
    } else if (std.mem.eql(u8, req.cmd, "fullscreen")) {
        ipc_ctx.server.toggleFullscreen();
        message = "fullscreen toggled";
    } else if (std.mem.eql(u8, req.cmd, "drag") or std.mem.eql(u8, req.cmd, "resize-drag")) {
        // Test path: performs the same begin/motion/end sequence a real
        // modifier+button drag would, relative to the current pointer.
        const arg = req.arg orelse "";
        const comma = std.mem.indexOfScalar(u8, arg, ',') orelse {
            writeAll(client, "{\"ok\":false,\"message\":\"expected dx,dy\"}\n");
            return 0;
        };
        const dx = std.fmt.parseFloat(f64, arg[0..comma]) catch {
            writeAll(client, "{\"ok\":false,\"message\":\"bad dx\"}\n");
            return 0;
        };
        const dy = std.fmt.parseFloat(f64, arg[comma + 1 ..]) catch {
            writeAll(client, "{\"ok\":false,\"message\":\"bad dy\"}\n");
            return 0;
        };
        const server = ipc_ctx.server;
        if (server.focused) |view| {
            if (!view.floating) {
                ok = false;
                message = "focused view is not floating";
            } else {
                const mode: GrabMode = if (std.mem.eql(u8, req.cmd, "drag")) .move else .resize;
                server.synthetic_mods = true;
                server.beginGrab(view, mode);
                server.warpPointer(server.cursor.*.x + dx, server.cursor.*.y + dy);
                server.synthetic_mods = false;
                server.grab = null;
                message = "dragged";
            }
        } else {
            ok = false;
            message = "no focused view";
        }
    } else if (std.mem.eql(u8, req.cmd, "state")) {
        const out = std.fmt.allocPrint(a, "workspace {d}, layout {s}, views {d}, focused {s}, hovered {s}, title {s}, popups {d}, frames {d}, dirty {d}", .{
            ipc_ctx.server.workspace + 1,
            ipc_ctx.server.layout.kind.name(),
            ipc_ctx.server.views.items.len,
            ipc_ctx.server.appId(ipc_ctx.server.focused),
            ipc_ctx.server.appId(ipc_ctx.server.pointer_view),
            titleOf(ipc_ctx.server.focused),
            ipc_ctx.server.popups.items.len,
            ipc_ctx.server.frames_rendered,
            @intFromBool(ipc_ctx.server.render_dirty),
        }) catch "state";
        message = out;
    } else if (std.mem.eql(u8, req.cmd, "render")) {
        // Force a repaint. Used by tests, and by anything that knows the screen
        // changed without a surface commit to say so.
        ipc_ctx.server.markDirty();
        message = "render requested";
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
        .popups = std.ArrayList(*Popup).init(alloc),
        .layers = std.ArrayList(*LayerSurface).init(alloc),
        .keyboards = std.ArrayList(*c.wlr_keyboard).init(alloc),
        .lifetimes = std.heap.ArenaAllocator.init(alloc),
        .config = config,
        .running = true,
    };
    defer server.views.deinit();
    defer server.popups.deinit();
    defer server.layers.deinit();
    defer server.keyboards.deinit();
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
    server.layer_shell = c.wlr_layer_shell_v1_create(server.display) orelse return error.LayerShellFailed;
    // Screencopy needs no compositor-side state; wlroots renders into the
    // requesting client's buffer.
    if (c.wlr_screencopy_manager_v1_create(server.display) == null) {
        std.log.warn("screencopy global unavailable", .{});
    }
    server.seat = c.wlr_seat_create(server.display, "seat0");

    server.cursor = c.wlr_cursor_create() orelse return error.CursorFailed;
    c.wlr_cursor_attach_output_layout(server.cursor, server.output_layout);
    server.cursor_mgr = c.wlr_xcursor_manager_create(null, 24) orelse return error.XcursorFailed;
    _ = c.wlr_xcursor_manager_load(server.cursor_mgr, 1.0);
    c.wlr_xcursor_manager_set_cursor_image(server.cursor_mgr, "left_ptr", server.cursor);

    const cursor_events = [_]struct { signal: *c.wl_signal, func: Notify }{
        .{ .signal = &server.cursor.*.events.motion, .func = onCursorMotion },
        .{ .signal = &server.cursor.*.events.motion_absolute, .func = onCursorMotionAbsolute },
        .{ .signal = &server.cursor.*.events.button, .func = onCursorButton },
        .{ .signal = &server.cursor.*.events.axis, .func = onCursorAxis },
        .{ .signal = &server.cursor.*.events.frame, .func = onCursorFrame },
    };
    for (cursor_events) |item| {
        const ctx = arena.allocator().create(Ctx) catch return error.OutOfMemory;
        ctx.* = .{ .server = &server };
        attach(ctx, item.signal, item.func);
    }

    const new_output = arena.allocator().create(Ctx) catch return error.OutOfMemory;
    new_output.* = .{ .server = &server };
    attach(new_output, &server.backend.*.events.new_output, onNewOutput);

    const new_xdg = arena.allocator().create(Ctx) catch return error.OutOfMemory;
    new_xdg.* = .{ .server = &server };
    attach(new_xdg, &server.xdg_shell.*.events.new_surface, onNewXdgSurface);

    const new_layer = arena.allocator().create(Ctx) catch return error.OutOfMemory;
    new_layer.* = .{ .server = &server };
    attach(new_layer, &server.layer_shell.*.events.new_surface, onNewLayerSurface);

    const new_input = arena.allocator().create(Ctx) catch return error.OutOfMemory;
    new_input.* = .{ .server = &server };
    attach(new_input, &server.backend.*.events.new_input, onNewInput);

    const requested_socket = if (socket_path.len > 0) socket_path else default_socket;
    try startIpc(&server, requested_socket);

    if (!c.wlr_backend_start(server.backend)) return error.BackendStartFailed;

    // The headless backend starts with no inputs, and may or may not create an
    // output, so fill in whatever is missing for a usable test setup.
    if (headless) {
        if (findHeadlessBackend(server.backend)) |hb| {
            const pointer = c.wlr_headless_add_input_device(hb, c.WLR_INPUT_DEVICE_POINTER);
            if (pointer == null) std.log.warn("headless pointer unavailable", .{});
            if (server.outputs == 0) {
                const output = c.wlr_headless_add_output(hb, 1280, 720);
                if (output != null) {
                    std.log.info("headless output {d}x{d}", .{ output.*.width, output.*.height });
                }
            }
        } else {
            std.log.warn("no headless backend found", .{});
        }
    }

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

fn headlessFind(backend: [*c]c.wlr_backend, data: ?*anyopaque) callconv(.c) void {
    const slot: *?*c.wlr_backend = @ptrCast(@alignCast(data.?));
    if (slot.* == null and c.wlr_backend_is_headless(backend)) slot.* = backend;
}

/// wlr_backend_autocreate can wrap the headless backend in a multi backend,
/// in which case wlr_backend_is_headless() is false for the returned pointer.
fn findHeadlessBackend(backend: *c.wlr_backend) ?*c.wlr_backend {
    if (c.wlr_backend_is_headless(backend)) return backend;
    if (!c.wlr_backend_is_multi(backend)) return null;
    var found: ?*c.wlr_backend = null;
    c.wlr_multi_for_each_backend(backend, headlessFind, @ptrCast(&found));
    return found;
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
