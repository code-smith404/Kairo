const std = @import("std");

pub const max_tags: usize = 32;
pub const default_count: usize = 9;

/// Workspace ("tag") state for one output. Bit N means tag N is used.
pub const TagSet = struct {
    active: u32 = 1,
    occupied: u32 = 1,
    previous: u32 = 1,

    pub fn mask(count: usize) u32 {
        const n = @min(count, max_tags);
        if (n >= 32) return 0xffffffff;
        if (n == 0) return 0;
        return (@as(u32, 1) << @intCast(n)) - 1;
    }

    pub fn isVisible(self: TagSet, index: usize) bool {
        if (index >= max_tags) return false;
        return (self.active & (@as(u32, 1) << @intCast(index))) != 0;
    }

    pub fn isOccupied(self: TagSet, index: usize) bool {
        if (index >= max_tags) return false;
        return (self.occupied & (@as(u32, 1) << @intCast(index))) != 0;
    }

    pub fn view(self: *TagSet, index: usize, count: usize) void {
        if (index >= @min(count, max_tags)) return;
        const bit = @as(u32, 1) << @intCast(index);
        if (self.active != bit) self.previous = self.active;
        self.active = bit;
    }

    pub fn toggleView(self: *TagSet, index: usize, count: usize) void {
        if (index >= @min(count, max_tags)) return;
        const bit = @as(u32, 1) << @intCast(index);
        if (self.active == bit) return;
        self.previous = self.active;
        self.active ^= bit;
    }

    /// Move the focused window to `index`. Emptying the current tag makes it
    /// disappear from the bar, matching dwm-style tag behaviour.
    pub fn moveWindowTo(self: *TagSet, from: usize, index: usize, count: usize) void {
        if (index >= @min(count, max_tags)) return;
        const target = @as(u32, 1) << @intCast(index);
        self.occupied |= target;
        if (from < max_tags) {
            const source = @as(u32, 1) << @intCast(from);
            if (source != target) self.occupied &= ~source;
        }
    }

    /// Sequential with wrap-around. Occupancy is presented in the bar, but
    /// never makes navigation skip a workspace unexpectedly.
    pub fn next(self: TagSet, count: usize) usize {
        const n = @min(count, max_tags);
        if (n == 0) return 0;
        return (self.currentIndex() + 1) % n;
    }

    pub fn prev(self: TagSet, count: usize) usize {
        const n = @min(count, max_tags);
        if (n == 0) return 0;
        return (self.currentIndex() + n - 1) % n;
    }

    pub fn previousIndex(self: TagSet) usize {
        var i: usize = 0;
        while (i < max_tags) : (i += 1) {
            if ((self.previous & (@as(u32, 1) << @intCast(i))) != 0) return i;
        }
        return 0;
    }

    pub fn currentIndex(self: TagSet) usize {
        var i: usize = 0;
        while (i < max_tags) : (i += 1) {
            if (self.isVisible(i)) return i;
        }
        return 0;
    }
};
