//! `kairo screenshot` — captures an output via wlr-screencopy and writes a
//! PNG. Compiled into the kairo CLI only with -Dscreenshot-bin so the default
//! build keeps its no-system-dependency guarantee.
//!
//! Takes the first output of the compositor it connects to (WAYLAND_DISPLAY
//! or the usual wayland env).

const std = @import("std");
const kairo = @import("kairo");

const c = @cImport({
    @cInclude("wayland-client.h");
    @cInclude("wlr-screencopy-unstable-v1-client-protocol.h");
});

const State = struct {
    shm: ?*c.struct_wl_shm = null,
    output: ?*c.struct_wl_output = null,
    manager: ?*c.struct_zwlr_screencopy_manager_v1 = null,
    buffer: ?*c.struct_wl_buffer = null,
    map: ?[]align(std.heap.page_size_min) u8 = null,
    map_fd: std.posix.fd_t = -1,
    width: u32 = 0,
    height: u32 = 0,
    stride: u32 = 0,
    /// wl_shm format the compositor advertised for this frame. It is not
    /// always XRGB8888: GLES2 outputs without EXT_read_format_bgra report
    /// XBGR8888, and assuming XRGB there rotates the channels in the capture.
    format: u32 = 0,
    y_invert: bool = false,
    done: bool = false,
    failed: bool = false,

    fn release(self: *State) void {
        if (self.buffer) |buffer| c.wl_buffer_destroy(buffer);
        if (self.map) |map| std.posix.munmap(map);
        if (self.map_fd >= 0) std.posix.close(self.map_fd);
        self.buffer = null;
        self.map = null;
        self.map_fd = -1;
    }
};

fn registryGlobal(data: ?*anyopaque, registry: ?*c.struct_wl_registry, name: u32, interface: [*c]const u8, version: u32) callconv(.c) void {
    const state: *State = @ptrCast(@alignCast(data.?));
    const iface = std.mem.span(interface);
    if (std.mem.eql(u8, iface, "wl_shm")) {
        state.shm = @ptrCast(c.wl_registry_bind(registry, name, &c.wl_shm_interface, 1));
    } else if (std.mem.eql(u8, iface, "wl_output")) {
        if (state.output == null) {
            state.output = @ptrCast(c.wl_registry_bind(registry, name, &c.wl_output_interface, @min(version, 1)));
        }
    } else if (std.mem.eql(u8, iface, "zwlr_screencopy_manager_v1")) {
        state.manager = @ptrCast(c.wl_registry_bind(registry, name, &c.zwlr_screencopy_manager_v1_interface, @min(version, 1)));
    }
}

fn registryRemove(data: ?*anyopaque, registry: ?*c.struct_wl_registry, name: u32) callconv(.c) void {
    _ = data;
    _ = registry;
    _ = name;
}

fn frameBuffer(data: ?*anyopaque, frame: ?*c.struct_zwlr_screencopy_frame_v1, format: u32, width: u32, height: u32, stride: u32) callconv(.c) void {
    const state: *State = @ptrCast(@alignCast(data.?));
    state.width = width;
    state.height = height;
    state.stride = stride;
    state.format = format;

    const size = @as(usize, stride) * height;
    const fd = std.posix.memfd_create("kairo-shot", 0) catch {
        state.failed = true;
        return;
    };
    std.posix.ftruncate(fd, size) catch {
        std.posix.close(fd);
        state.failed = true;
        return;
    };
    const map = std.posix.mmap(null, size, std.posix.PROT.READ | std.posix.PROT.WRITE, .{ .TYPE = .SHARED }, fd, 0) catch {
        std.posix.close(fd);
        state.failed = true;
        return;
    };
    state.map = map;
    state.map_fd = fd;

    const pool = c.wl_shm_create_pool(state.shm, fd, @intCast(size));
    defer c.wl_shm_pool_destroy(pool);
    // The protocol requires the buffer to carry exactly the advertised
    // format; substituting XRGB8888 for ARGB8888 (both look like "0" in some
    // wrappers) makes wlroots reject the copy with an invalid-buffer error.
    if (!isShmArgbLayout(format)) {
        std.log.err("screencopy advertised unsupported format 0x{x}", .{format});
        state.failed = true;
        return;
    }
    state.buffer = c.wl_shm_pool_create_buffer(pool, 0, @intCast(width), @intCast(height), @intCast(stride), format);
    if (state.buffer == null) {
        state.failed = true;
        return;
    }
    c.zwlr_screencopy_frame_v1_copy(frame, state.buffer);
}

fn frameNoop(data: ?*anyopaque, frame: ?*c.struct_zwlr_screencopy_frame_v1) callconv(.c) void {
    _ = data;
    _ = frame;
}

fn frameFlags(data: ?*anyopaque, frame: ?*c.struct_zwlr_screencopy_frame_v1, flags: u32) callconv(.c) void {
    _ = frame;
    const state: *State = @ptrCast(@alignCast(data.?));
    state.y_invert = flags & 1 != 0; // zwlr_screencopy_frame_v1.flags.y_invert
}

fn frameReady(data: ?*anyopaque, frame: ?*c.struct_zwlr_screencopy_frame_v1, tv_sec_hi: u32, tv_sec_lo: u32, tv_nsec: u32) callconv(.c) void {
    _ = frame;
    _ = tv_sec_hi;
    _ = tv_sec_lo;
    _ = tv_nsec;
    const state: *State = @ptrCast(@alignCast(data.?));
    state.done = true;
}

fn frameFailed(data: ?*anyopaque, frame: ?*c.struct_zwlr_screencopy_frame_v1) callconv(.c) void {
    _ = frame;
    const state: *State = @ptrCast(@alignCast(data.?));
    state.failed = true;
}

/// True for the four packed 32-bit formats a screencopy frame can advertise.
fn isShmArgbLayout(format: u32) bool {
    return kairo.png.packedFormat(format) != null;
}

/// Packed ARGB-layout bytes (possibly y-inverted) into top-down RGB.
fn toRgb(alloc: std.mem.Allocator, state: *State) ![]u8 {
    const format = kairo.png.packedFormat(state.format) orelse return error.UnsupportedFormat;
    return kairo.png.packedToRgb(
        alloc,
        state.width,
        state.height,
        state.stride,
        format,
        state.y_invert,
        state.map.?,
    );
}

/// What a successful capture produced, so the CLI can report the pixel format
/// the compositor chose instead of silently assuming XRGB8888.
pub const Capture = struct {
    width: u32,
    height: u32,
    format: kairo.png.PackedFormat,
};

/// Captures the first output and writes a PNG to `path`.
pub fn capture(alloc: std.mem.Allocator, path: []const u8) !Capture {
    const display = c.wl_display_connect(null) orelse return error.NoWaylandDisplay;
    defer c.wl_display_disconnect(display);

    var state = State{};
    const registry = c.wl_display_get_registry(display);
    const registry_listener = c.wl_registry_listener{
        .global = registryGlobal,
        .global_remove = registryRemove,
    };
    _ = c.wl_registry_add_listener(registry, &registry_listener, &state);
    _ = c.wl_display_roundtrip(display);

    if (state.shm == null or state.manager == null or state.output == null) {
        return error.CompositorLacksScreencopy;
    }

    const frame = c.zwlr_screencopy_manager_v1_capture_output(state.manager, 0, state.output);
    if (frame == null) return error.CaptureFailed;
    const frame_listener = c.zwlr_screencopy_frame_v1_listener{
        .buffer = frameBuffer,
        .buffer_done = frameNoop,
        .flags = frameFlags,
        .ready = frameReady,
        .failed = frameFailed,
    };
    _ = c.zwlr_screencopy_frame_v1_add_listener(frame, &frame_listener, &state);

    // Bounded wait: a compositor that never answers must not hang the CLI.
    const deadline = std.time.milliTimestamp() + 10_000;
    while (!state.done and !state.failed and std.time.milliTimestamp() < deadline) {
        _ = c.wl_display_flush(display);
        var fds = [_]std.posix.pollfd{.{ .fd = c.wl_display_get_fd(display), .events = std.posix.POLL.IN, .revents = 0 }};
        const ready = std.posix.poll(&fds, 500) catch break;
        if (ready > 0 and c.wl_display_dispatch(display) < 0) break;
    }
    defer state.release();

    if (state.failed) return error.CaptureFailed;
    if (!state.done) return error.CaptureTimeout;
    if (state.map == null or state.width == 0 or state.height == 0) return error.CaptureFailed;

    const rgb = try toRgb(alloc, &state);
    defer alloc.free(rgb);
    const png = try kairo.png.encodeRgb(alloc, rgb, state.width, state.height);
    defer alloc.free(png);

    var file = try std.fs.cwd().createFile(path, .{});
    defer file.close();
    try file.writeAll(png);

    return .{
        .width = state.width,
        .height = state.height,
        .format = kairo.png.packedFormat(state.format) orelse return error.UnsupportedFormat,
    };
}
