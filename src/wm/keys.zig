const std = @import("std");

pub const Mods = struct {
    logo: bool = false,
    ctrl: bool = false,
    alt: bool = false,
    shift: bool = false,

    pub fn parse(text: []const u8) !Mods {
        var mods: Mods = .{};
        const trimmed = std.mem.trim(u8, text, " \t");
        if (trimmed.len == 0 or std.ascii.eqlIgnoreCase(trimmed, "none")) return mods;
        var it = std.mem.tokenizeAny(u8, trimmed, "+,");
        while (it.next()) |tok| {
            const t = std.mem.trim(u8, tok, " \t");
            if (t.len == 0) continue;
            if (std.ascii.eqlIgnoreCase(t, "super") or std.ascii.eqlIgnoreCase(t, "mod4") or
                std.ascii.eqlIgnoreCase(t, "logo") or std.ascii.eqlIgnoreCase(t, "win"))
            {
                mods.logo = true;
            } else if (std.ascii.eqlIgnoreCase(t, "ctrl") or std.ascii.eqlIgnoreCase(t, "control")) {
                mods.ctrl = true;
            } else if (std.ascii.eqlIgnoreCase(t, "alt") or std.ascii.eqlIgnoreCase(t, "mod1")) {
                mods.alt = true;
            } else if (std.ascii.eqlIgnoreCase(t, "shift")) {
                mods.shift = true;
            } else {
                return error.UnknownModifier;
            }
        }
        return mods;
    }

    pub fn eql(a: Mods, b: Mods) bool {
        return a.logo == b.logo and a.ctrl == b.ctrl and a.alt == b.alt and a.shift == b.shift;
    }

    pub fn label(self: Mods, buf: []u8) []const u8 {
        var fbs = std.io.fixedBufferStream(buf);
        const w = fbs.writer();
        var first = true;
        const parts = [_]struct { on: bool, name: []const u8 }{
            .{ .on = self.logo, .name = "Super" },
            .{ .on = self.ctrl, .name = "Ctrl" },
            .{ .on = self.alt, .name = "Alt" },
            .{ .on = self.shift, .name = "Shift" },
        };
        for (parts) |p| {
            if (!p.on) continue;
            if (!first) w.writeByte('+') catch break;
            w.writeAll(p.name) catch break;
            first = false;
        }
        if (first) return "None";
        return fbs.getWritten();
    }
};

pub const KeySpec = union(enum) {
    name: []const u8,
    code: u32,

    pub fn parse(text: []const u8) !KeySpec {
        const t = std.mem.trim(u8, text, " \t");
        if (t.len == 0) return error.EmptyKey;
        if (std.mem.startsWith(u8, t, "code:")) {
            const code = std.fmt.parseInt(u32, t[5..], 10) catch return error.InvalidKeyCode;
            if (code == 0 or code > 1000) return error.InvalidKeyCode;
            return .{ .code = code };
        }
        if (t.len > 32) return error.KeyNameTooLong;
        for (t) |ch| {
            if (!(std.ascii.isAlphanumeric(ch) or ch == '_' or ch == '-' or ch == '+' or ch == '.')) {
                return error.InvalidKeyName;
            }
        }
        return .{ .name = t };
    }

    pub fn label(self: KeySpec) []const u8 {
        return switch (self) {
            .name => |n| n,
            .code => |c| blk: {
                const buf = &key_code_buf;
                break :blk std.fmt.bufPrint(buf, "code:{d}", .{c}) catch "key";
            },
        };
    }

    threadlocal var key_code_buf: [24]u8 = undefined;
};

pub const Action = enum {
    spawn,
    close,
    quit,
    reload,
    workspace,
    move_to_workspace,
    toggle_layout,
    set_layout,
    focus_next,
    focus_prev,
    move_next,
    move_prev,
    fullscreen,
    toggle_float,
    toggle_bar,
    screenshot,
    lock,
    launcher,
    resize,
    toggle_gaps,
    volume_up,
    volume_down,
    mute,
    brightness_up,
    brightness_down,
    next_workspace,
    prev_workspace,

    pub fn parse(text: []const u8) ?Action {
        const t = std.mem.trim(u8, text, " \t");
        const table = [_]struct { name: []const u8, action: Action }{
            .{ .name = "spawn", .action = .spawn },
            .{ .name = "exec", .action = .spawn },
            .{ .name = "close", .action = .close },
            .{ .name = "killclient", .action = .close },
            .{ .name = "quit", .action = .quit },
            .{ .name = "reload", .action = .reload },
            .{ .name = "workspace", .action = .workspace },
            .{ .name = "view", .action = .workspace },
            .{ .name = "movetoworkspace", .action = .move_to_workspace },
            .{ .name = "tag", .action = .move_to_workspace },
            .{ .name = "togglelayout", .action = .toggle_layout },
            .{ .name = "layout", .action = .set_layout },
            .{ .name = "focusnext", .action = .focus_next },
            .{ .name = "focusprev", .action = .focus_prev },
            .{ .name = "movenext", .action = .move_next },
            .{ .name = "moveprev", .action = .move_prev },
            .{ .name = "fullscreen", .action = .fullscreen },
            .{ .name = "togglefloat", .action = .toggle_float },
            .{ .name = "togglebar", .action = .toggle_bar },
            .{ .name = "screenshot", .action = .screenshot },
            .{ .name = "lock", .action = .lock },
            .{ .name = "launcher", .action = .launcher },
            .{ .name = "resize", .action = .resize },
            .{ .name = "togglegaps", .action = .toggle_gaps },
            .{ .name = "volumeup", .action = .volume_up },
            .{ .name = "volumedown", .action = .volume_down },
            .{ .name = "mute", .action = .mute },
            .{ .name = "brightnessup", .action = .brightness_up },
            .{ .name = "brightnessdown", .action = .brightness_down },
            .{ .name = "nextworkspace", .action = .next_workspace },
            .{ .name = "prevworkspace", .action = .prev_workspace },
        };
        for (table) |row| {
            if (std.ascii.eqlIgnoreCase(t, row.name)) return row.action;
        }
        return null;
    }

    pub fn name(self: Action) []const u8 {
        return switch (self) {
            .spawn => "spawn",
            .close => "close",
            .quit => "quit",
            .reload => "reload",
            .workspace => "workspace",
            .move_to_workspace => "movetoworkspace",
            .toggle_layout => "togglelayout",
            .set_layout => "layout",
            .focus_next => "focusnext",
            .focus_prev => "focusprev",
            .move_next => "movenext",
            .move_prev => "moveprev",
            .fullscreen => "fullscreen",
            .toggle_float => "togglefloat",
            .toggle_bar => "togglebar",
            .screenshot => "screenshot",
            .lock => "lock",
            .launcher => "launcher",
            .resize => "resize",
            .toggle_gaps => "togglegaps",
            .volume_up => "volumeup",
            .volume_down => "volumedown",
            .mute => "mute",
            .brightness_up => "brightnessup",
            .brightness_down => "brightnessdown",
            .next_workspace => "nextworkspace",
            .prev_workspace => "prevworkspace",
        };
    }

    pub fn requiresArg(self: Action) bool {
        return switch (self) {
            .spawn, .workspace, .move_to_workspace, .set_layout, .resize => true,
            else => false,
        };
    }
};

pub const Binding = struct {
    mods: []const u8 = "",
    key: []const u8 = "",
    action: []const u8 = "",
    arg: ?[]const u8 = null,
};

pub const Normalized = struct {
    mods: Mods,
    key: KeySpec,
    action: Action,
    arg: ?[]const u8,
};

pub fn normalize(binding: Binding) !Normalized {
    return .{
        .mods = try Mods.parse(binding.mods),
        .key = try KeySpec.parse(binding.key),
        .action = Action.parse(binding.action) orelse return error.UnknownAction,
        .arg = binding.arg,
    };
}

pub fn sameCombo(a: Normalized, b: Normalized) bool {
    if (!Mods.eql(a.mods, b.mods)) return false;
    return switch (a.key) {
        .code => |code| switch (b.key) {
            .code => |other| code == other,
            .name => false,
        },
        .name => |name| switch (b.key) {
            .name => |other| std.ascii.eqlIgnoreCase(name, other),
            .code => false,
        },
    };
}

pub const Duplicate = struct { first: usize, second: usize };

pub fn findDuplicate(bindings: []const Binding) ?Duplicate {
    for (bindings, 0..) |a, i| {
        const na = normalize(a) catch continue;
        for (bindings[i + 1 ..], i + 1..) |b, j| {
            const nb = normalize(b) catch continue;
            if (sameCombo(na, nb)) return .{ .first = i, .second = j };
        }
    }
    return null;
}
