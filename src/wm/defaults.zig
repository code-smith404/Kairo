const std = @import("std");
const keys = @import("keys.zig");

/// Bindings shipped with Kairo. JSON keys in the config override these
/// wholesale, which is why every default shortcut is listed here.
pub const default_bindings = [_]keys.Binding{
    .{ .mods = "super", .key = "Return", .action = "spawn", .arg = "terminal" },
    .{ .mods = "super", .key = "d", .action = "launcher" },
    .{ .mods = "super", .key = "q", .action = "close" },
    .{ .mods = "super+shift", .key = "e", .action = "quit" },
    .{ .mods = "super", .key = "r", .action = "reload" },
    .{ .mods = "super", .key = "f", .action = "fullscreen" },
    .{ .mods = "super", .key = "v", .action = "togglefloat" },
    .{ .mods = "super", .key = "space", .action = "togglelayout" },
    .{ .mods = "super+shift", .key = "space", .action = "togglebar" },
    .{ .mods = "super", .key = "t", .action = "layout", .arg = "tile" },
    .{ .mods = "super", .key = "m", .action = "layout", .arg = "monocle" },
    .{ .mods = "super", .key = "e", .action = "layout", .arg = "dwindle" },
    .{ .mods = "super", .key = "g", .action = "layout", .arg = "grid" },
    .{ .mods = "super", .key = "Left", .action = "focusprev" },
    .{ .mods = "super", .key = "Right", .action = "focusnext" },
    .{ .mods = "super+shift", .key = "Left", .action = "moveprev" },
    .{ .mods = "super+shift", .key = "Right", .action = "movenext" },
    .{ .mods = "super", .key = "1", .action = "workspace", .arg = "1" },
    .{ .mods = "super", .key = "2", .action = "workspace", .arg = "2" },
    .{ .mods = "super", .key = "3", .action = "workspace", .arg = "3" },
    .{ .mods = "super", .key = "4", .action = "workspace", .arg = "4" },
    .{ .mods = "super", .key = "5", .action = "workspace", .arg = "5" },
    .{ .mods = "super", .key = "6", .action = "workspace", .arg = "6" },
    .{ .mods = "super", .key = "7", .action = "workspace", .arg = "7" },
    .{ .mods = "super", .key = "8", .action = "workspace", .arg = "8" },
    .{ .mods = "super", .key = "9", .action = "workspace", .arg = "9" },
    .{ .mods = "super+shift", .key = "1", .action = "movetoworkspace", .arg = "1" },
    .{ .mods = "super+shift", .key = "2", .action = "movetoworkspace", .arg = "2" },
    .{ .mods = "super+shift", .key = "3", .action = "movetoworkspace", .arg = "3" },
    .{ .mods = "super+shift", .key = "4", .action = "movetoworkspace", .arg = "4" },
    .{ .mods = "super+shift", .key = "5", .action = "movetoworkspace", .arg = "5" },
    .{ .mods = "super+shift", .key = "6", .action = "movetoworkspace", .arg = "6" },
    .{ .mods = "super+shift", .key = "7", .action = "movetoworkspace", .arg = "7" },
    .{ .mods = "super+shift", .key = "8", .action = "movetoworkspace", .arg = "8" },
    .{ .mods = "super+shift", .key = "9", .action = "movetoworkspace", .arg = "9" },
    .{ .mods = "super", .key = "minus", .action = "resize", .arg = "-0.05" },
    .{ .mods = "super", .key = "equal", .action = "resize", .arg = "0.05" },
    .{ .mods = "super", .key = "p", .action = "screenshot" },
    .{ .mods = "super", .key = "l", .action = "lock" },
    .{ .mods = "super+shift", .key = "g", .action = "togglegaps" },
    .{ .mods = "", .key = "XF86AudioRaiseVolume", .action = "volumeup" },
    .{ .mods = "", .key = "XF86AudioLowerVolume", .action = "volumedown" },
    .{ .mods = "", .key = "XF86AudioMute", .action = "mute" },
    .{ .mods = "", .key = "XF86MonBrightnessUp", .action = "brightnessup" },
    .{ .mods = "", .key = "XF86MonBrightnessDown", .action = "brightnessdown" },
};

pub const layout_names = [_][]const u8{ "tile", "monocle", "dwindle", "grid", "deck", "fair", "scroller" };

pub fn isLayoutName(name: []const u8) bool {
    for (layout_names) |candidate| {
        if (std.ascii.eqlIgnoreCase(name, candidate)) return true;
    }
    return false;
}
