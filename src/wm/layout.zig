const std = @import("std");

pub const Rect = struct {
    x: i32,
    y: i32,
    w: i32,
    h: i32,

    pub fn right(self: Rect) i32 {
        return self.x + self.w;
    }
    pub fn bottom(self: Rect) i32 {
        return self.y + self.h;
    }
    pub fn eql(a: Rect, b: Rect) bool {
        return a.x == b.x and a.y == b.y and a.w == b.w and a.h == b.h;
    }
    pub fn contains(self: Rect, px: i32, py: i32) bool {
        return px >= self.x and py >= self.y and px < self.right() and py < self.bottom();
    }
};

pub const Gaps = struct {
    inner: i32 = 8,
    outer: i32 = 8,
};

pub const MainPosition = enum { left, right, top, bottom };

pub const Kind = enum {
    tile,
    monocle,
    dwindle,
    grid,
    deck,
    fair,
    scroller,

    pub fn parse(text: []const u8) ?Kind {
        if (std.ascii.eqlIgnoreCase(text, "tile")) return .tile;
        if (std.ascii.eqlIgnoreCase(text, "monocle")) return .monocle;
        if (std.ascii.eqlIgnoreCase(text, "dwindle")) return .dwindle;
        if (std.ascii.eqlIgnoreCase(text, "grid")) return .grid;
        if (std.ascii.eqlIgnoreCase(text, "deck")) return .deck;
        if (std.ascii.eqlIgnoreCase(text, "fair")) return .fair;
        if (std.ascii.eqlIgnoreCase(text, "scroller")) return .scroller;
        return null;
    }

    pub fn name(self: Kind) []const u8 {
        return @tagName(self);
    }

    pub fn next(self: Kind) Kind {
        return switch (self) {
            .tile => .monocle,
            .monocle => .dwindle,
            .dwindle => .grid,
            .grid => .deck,
            .deck => .fair,
            .fair => .scroller,
            .scroller => .tile,
        };
    }
};

pub const State = struct {
    kind: Kind = .tile,
    main_factor: f32 = 0.6,
    master_count: usize = 1,
    main_position: MainPosition = .left,
    scroller_index: usize = 0,
    scroller_proportion: f32 = 0.9,
    scroller_structs: i32 = 20,

    pub fn resizeMain(self: *State, delta: f32) void {
        self.main_factor = std.math.clamp(self.main_factor + delta, 0.05, 0.95);
    }

    pub fn cycleMasterCount(self: *State, delta: isize) void {
        const next: isize = @as(isize, @intCast(self.master_count)) + delta;
        self.master_count = @intCast(std.math.clamp(next, 0, 9));
    }
};

fn split(total: i32, count: usize, gap: i32) i32 {
    if (count == 0) return 0;
    const g: i32 = @max(gap, 0);
    const usable = total - g * @as(i32, @intCast(count - 1));
    return @max(@divTrunc(usable, @as(i32, @intCast(count))), 1);
}

fn innerArea(area: Rect, gaps: Gaps) Rect {
    const ox = @max(gaps.outer, 0);
    return .{
        .x = area.x + ox,
        .y = area.y + ox,
        .w = @max(area.w - ox * 2, 1),
        .h = @max(area.h - ox * 2, 1),
    };
}

/// Compute tiling rectangles for `n` windows. Caller owns the returned slice.
/// Tiling layouts partition the inner area exactly; scroller intentionally
/// extends past the right edge and is clipped by the compositor.
pub fn compute(alloc: std.mem.Allocator, state: State, n: usize, area: Rect, gaps: Gaps) ![]Rect {
    const out = try alloc.alloc(Rect, n);
    errdefer alloc.free(out);
    if (n == 0) return out;
    if (state.kind == .scroller) {
        const inner = innerArea(area, gaps);
        const win_w = @max(@as(i32, @intFromFloat(@as(f32, @floatFromInt(inner.w)) * std.math.clamp(state.scroller_proportion, 0.3, 1.0))), 1);
        const step = win_w + @max(gaps.inner, 0);
        const offset = @as(i32, @intCast(state.scroller_index)) * step;
        for (out, 0..) |*r, i| {
            r.* = .{
                .x = inner.x + state.scroller_structs + @as(i32, @intCast(i)) * step - offset,
                .y = inner.y,
                .w = win_w,
                .h = inner.h,
            };
        }
        return out;
    }
    if (state.kind == .monocle or state.kind == .deck) {
        const inner = innerArea(area, gaps);
        for (out) |*r| r.* = inner;
        return out;
    }
    if (state.kind == .grid or state.kind == .fair) {
        const inner = innerArea(area, gaps);
        const cols: usize = @intFromFloat(@ceil(std.math.sqrt(@as(f64, @floatFromInt(n)))));
        const rows = (n + cols - 1) / cols;
        const cell_h = split(inner.h, rows, gaps.inner);
        var index: usize = 0;
        for (0..rows) |row| {
            const remaining = n - index;
            const in_row = @min(cols, remaining);
            const cell_w = split(inner.w, in_row, gaps.inner);
            for (0..in_row) |col| {
                out[index] = .{
                    .x = inner.x + @as(i32, @intCast(col)) * (cell_w + @max(gaps.inner, 0)),
                    .y = inner.y + @as(i32, @intCast(row)) * (cell_h + @max(gaps.inner, 0)),
                    .w = cell_w,
                    .h = cell_h,
                };
                index += 1;
            }
        }
        return out;
    }
    if (state.kind == .dwindle) {
        var rect = innerArea(area, gaps);
        const g = @max(gaps.inner, 0);
        for (out, 0..) |*r, i| {
            if (i == n - 1) {
                r.* = rect;
                break;
            }
            const vertical = (i % 2) == 0;
            if (vertical) {
                const cut = split(rect.w, 2, g);
                r.* = .{ .x = rect.x, .y = rect.y, .w = cut, .h = rect.h };
                rect = .{ .x = rect.x + cut + g, .y = rect.y, .w = @max(rect.w - cut - g, 1), .h = rect.h };
            } else {
                const cut = split(rect.h, 2, g);
                r.* = .{ .x = rect.x, .y = rect.y, .w = rect.w, .h = cut };
                rect = .{ .x = rect.x, .y = rect.y + cut + g, .w = rect.w, .h = @max(rect.h - cut - g, 1) };
            }
        }
        return out;
    }

    // Tile: master column plus stack.
    const inner = innerArea(area, gaps);
    const g = @max(gaps.inner, 0);
    const n_master = @min(@max(state.master_count, 0), n);
    const n_stack = n - n_master;
    const horizontal = state.main_position == .left or state.main_position == .right;
    const factor = std.math.clamp(state.main_factor, 0.05, 0.95);

    var master = inner;
    var stack = inner;
    if (n_master > 0 and n_stack > 0) {
        if (horizontal) {
            const master_w = @max(@as(i32, @intFromFloat(@as(f32, @floatFromInt(inner.w)) * factor)), 1);
            master.w = master_w;
            stack.w = @max(inner.w - master_w - g, 1);
            if (state.main_position == .right) {
                master.x = inner.right() - master_w;
                stack.x = inner.x;
            } else {
                stack.x = inner.x + master_w + g;
            }
        } else {
            const master_h = @max(@as(i32, @intFromFloat(@as(f32, @floatFromInt(inner.h)) * factor)), 1);
            master.h = master_h;
            stack.h = @max(inner.h - master_h - g, 1);
            if (state.main_position == .bottom) {
                master.y = inner.bottom() - master_h;
                stack.y = inner.y;
            } else {
                stack.y = inner.y + master_h + g;
            }
        }
    } else if (n_master == 0) {
        master.w = 0;
        master.h = 0;
    } else {
        stack.w = 0;
        stack.h = 0;
    }

    if (n_master > 0) {
        const size = split(if (horizontal) master.h else master.w, n_master, g);
        for (0..n_master) |i| {
            if (horizontal) {
                out[i] = .{ .x = master.x, .y = master.y + @as(i32, @intCast(i)) * (size + g), .w = master.w, .h = size };
            } else {
                out[i] = .{ .x = master.x + @as(i32, @intCast(i)) * (size + g), .y = master.y, .w = size, .h = master.h };
            }
        }
    }
    if (n_stack > 0) {
        const size = split(if (horizontal) stack.h else stack.w, n_stack, g);
        for (0..n_stack) |i| {
            const idx = n_master + i;
            if (horizontal) {
                out[idx] = .{ .x = stack.x, .y = stack.y + @as(i32, @intCast(i)) * (size + g), .w = stack.w, .h = size };
            } else {
                out[idx] = .{ .x = stack.x + @as(i32, @intCast(i)) * (size + g), .y = stack.y, .w = size, .h = stack.h };
            }
        }
    }
    return out;
}
