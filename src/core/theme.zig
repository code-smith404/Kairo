//! Theme palettes and generators for Rofi, GTK and the bar. Themes are data
//! (built-in or `data/themes/<name>.json`), so adding one never touches code.

const std = @import("std");
const config = @import("config.zig");
const util = @import("util.zig");

pub const Theme = struct {
    name: []const u8,
    label: []const u8,
    dark: bool = true,
    background: []const u8 = "#0e1116",
    surface: []const u8 = "#161b24",
    surface_alt: []const u8 = "#1d2430",
    foreground: []const u8 = "#e6e8ef",
    muted: []const u8 = "#9aa3b2",
    accent: []const u8 = "#7aa2f7",
    accent_alt: []const u8 = "#bb9af7",
    success: []const u8 = "#9ece6a",
    warning: []const u8 = "#e0af68",
    danger: []const u8 = "#f7768e",
    border: []const u8 = "#2a3242",
};

pub const builtins = [_]Theme{
    .{
        .name = "kairo-ink",
        .label = "Kairo Ink",
        .background = "#0e1116",
        .surface = "#12151c",
        .surface_alt = "#1a2030",
        .foreground = "#e6e8ef",
        .muted = "#9aa3b2",
        .accent = "#7aa2f7",
        .accent_alt = "#bb9af7",
        .success = "#9ece6a",
        .warning = "#e0af68",
        .danger = "#f7768e",
        .border = "#26303f",
    },
    .{
        .name = "kairo-ember",
        .label = "Kairo Ember",
        .background = "#141110",
        .surface = "#1b1715",
        .surface_alt = "#26201c",
        .foreground = "#f2e9e1",
        .muted = "#b3a396",
        .accent = "#e8833a",
        .accent_alt = "#d9a441",
        .success = "#a3b86c",
        .warning = "#e0af68",
        .danger = "#e05c5c",
        .border = "#362c26",
    },
    .{
        .name = "kairo-paper",
        .label = "Kairo Paper",
        .dark = false,
        .background = "#f6f2ea",
        .surface = "#efe8dc",
        .surface_alt = "#e4dccd",
        .foreground = "#1f2328",
        .muted = "#5d6672",
        .accent = "#2f6fd0",
        .accent_alt = "#7a4fd0",
        .success = "#2f7d4f",
        .warning = "#9a6400",
        .danger = "#b3261e",
        .border = "#cfc5b4",
    },
};

pub fn find(alloc: std.mem.Allocator, themes_dir: ?[]const u8, name: []const u8) !Theme {
    if (themes_dir) |dir| {
        const filename = try std.fmt.allocPrint(alloc, "{s}.json", .{name});
        defer alloc.free(filename);
        const path = try std.fs.path.join(alloc, &.{ dir, filename });
        defer alloc.free(path);
        if (util.readFile(alloc, path, 256 * 1024)) |text| {
            defer alloc.free(text);
            if (std.json.parseFromSliceLeaky(Theme, alloc, text, .{ .ignore_unknown_fields = true, .allocate = .alloc_always })) |parsed| {
                return parsed;
            } else |_| {}
        } else |_| {}
    }
    for (builtins) |theme| {
        if (std.mem.eql(u8, theme.name, name)) return theme;
    }
    return error.ThemeNotFound;
}

pub fn all(alloc: std.mem.Allocator, themes_dir: ?[]const u8) ![]Theme {
    var list = std.ArrayList(Theme).init(alloc);
    for (builtins) |theme| try list.append(theme);
    if (themes_dir) |dir| {
        var d = std.fs.cwd().openDir(dir, .{ .iterate = true }) catch return list.toOwnedSlice();
        defer d.close();
        var it = d.iterate();
        while (try it.next()) |entry| {
            if (entry.kind != .file or !std.mem.endsWith(u8, entry.name, ".json")) continue;
            const path = try std.fs.path.join(alloc, &.{ dir, entry.name });
            defer alloc.free(path);
            const text = util.readFile(alloc, path, 256 * 1024) catch continue;
            defer alloc.free(text);
            const parsed = std.json.parseFromSliceLeaky(Theme, alloc, text, .{ .ignore_unknown_fields = true, .allocate = .alloc_always }) catch continue;
            var duplicate = false;
            for (list.items) |existing| {
                if (std.mem.eql(u8, existing.name, parsed.name)) duplicate = true;
            }
            if (!duplicate) try list.append(parsed);
        }
    }
    return list.toOwnedSlice();
}

pub fn apply(cfg: *config.Config, theme: Theme) void {
    cfg.appearance.theme = theme.name;
    cfg.appearance.accent = theme.accent;
    cfg.appearance.background = theme.background;
    cfg.appearance.foreground = theme.foreground;
    cfg.bar.background = theme.surface;
    cfg.bar.foreground = theme.foreground;
}

pub const Artifacts = struct {
    dir: []const u8,
    rofi: []const u8,
    gtk: []const u8,
};

/// Regenerate the files other programs consume (Rofi theme, GTK palette).
/// Writes under `<config_dir>/theme/`, never into system paths.
pub fn writeArtifacts(alloc: std.mem.Allocator, config_dir: []const u8, themes_dir: ?[]const u8, cfg: config.Config) !Artifacts {
    const found = try find(alloc, themes_dir, cfg.appearance.theme);
    const dir = try std.fs.path.join(alloc, &.{ config_dir, "theme" });
    try std.fs.cwd().makePath(dir);
    const rofi_path = try std.fs.path.join(alloc, &.{ dir, "rofi.rasi" });
    const gtk_path = try std.fs.path.join(alloc, &.{ dir, "gtk.css" });
    const rofi = try rofiRasi(alloc, found, cfg);
    const gtk = try gtkCss(alloc, found, cfg);
    try util.writeAtomic(rofi_path, rofi);
    try util.writeAtomic(gtk_path, gtk);
    return .{ .dir = dir, .rofi = rofi_path, .gtk = gtk_path };
}

pub fn rofiRasi(alloc: std.mem.Allocator, theme: Theme, cfg: config.Config) ![]u8 {
    const on_accent = util.readableOn(theme.accent);
    return std.fmt.allocPrint(alloc,
        \\/* Generated by `kairo theme export rofi` — edit the theme JSON, not this file. */
        \\* {{
        \\    bg:            {s};
        \\    bg-alt:        {s};
        \\    surface:       {s};
        \\    fg:            {s};
        \\    muted:         {s};
        \\    accent:        {s};
        \\    accent-alt:    {s};
        \\    urgent:        {s};
        \\    border:        {s};
        \\    on-accent:     {s};
        \\    font:          "{s}";
        \\    background-color: @bg;
        \\    text-color:    @fg;
        \\    border-radius: {d}px;
        \\    spacing:       8px;
        \\}}
        \\
        \\window {{
        \\    width:            640px;
        \\    padding:          14px;
        \\    border:           1px solid;
        \\    border-color:     @border;
        \\    border-radius:    {d}px;
        \\    background-color: @bg;
        \\}}
        \\
        \\inputbar {{
        \\    padding:          10px 12px;
        \\    spacing:          8px;
        \\    background-color: @surface;
        \\    border-radius:    {d}px;
        \\    text-color:       @fg;
        \\}}
        \\
        \\prompt, .prompt {{
        \\    text-color: @muted;
        \\}}
        \\
        \\entry {{
        \\    placeholder:     "Search applications…";
        \\    placeholder-color: @muted;
        \\    text-color:      @fg;
        \\}}
        \\
        \\listview {{
        \\    lines:           8;
        \\    columns:         1;
        \\    spacing:         4px;
        \\    margin:          10px 0 0 0;
        \\    scrollbar:       false;
        \\}}
        \\
        \\element {{
        \\    padding:         9px 12px;
        \\    spacing:         10px;
        \\    border-radius:   {d}px;
        \\    text-color:      @fg;
        \\}}
        \\
        \\element selected {{
        \\    background-color: @accent;
        \\    text-color:       @on-accent;
        \\}}
        \\
        \\element-icon {{
        \\    size: 22px;
        \\}}
        \\
        \\element-text {{
        \\    vertical-align: 0.5;
        \\}}
        \\
        \\scrollbar {{
        \\    width: 4px;
        \\    handle-color: @border;
        \\}}
        \\
        \\error {{
        \\    text-color: @urgent;
        \\}}
        \\
        \\mode-switcher {{
        \\    spacing: 8px;
        \\}}
        \\
        \\button {{
        \\    padding: 6px 10px;
        \\    border-radius: 6px;
        \\    text-color: @muted;
        \\}}
        \\
        \\button selected {{
        \\    background-color: @accent;
        \\    text-color: @on-accent;
        \\}}
        \\
    , .{
        theme.background,             theme.surface,                theme.surface_alt,                         theme.foreground,
        theme.muted,                  theme.accent,                 theme.accent_alt,                          theme.danger,
        theme.border,                 on_accent,                    cfg.appearance.font,                       cfg.appearance.corner_radius,
        cfg.appearance.corner_radius, cfg.appearance.corner_radius, @max(cfg.appearance.corner_radius - 2, 0),
    });
}

pub fn gtkCss(alloc: std.mem.Allocator, theme: Theme, cfg: config.Config) ![]u8 {
    return std.fmt.allocPrint(alloc,
        \\/* Generated by `kairo theme apply` — Kairo GTK palette. */
        \\@define-color theme_bg_color {s};
        \\@define-color theme_fg_color {s};
        \\@define-color theme_base_color {s};
        \\@define-color theme_text_color {s};
        \\@define-color theme_selected_bg_color {s};
        \\@define-color theme_selected_fg_color {s};
        \\@define-color theme_unfocused_bg_color {s};
        \\@define-color borders {s};
        \\@define-color accent_color {s};
        \\@define-color warning_color {s};
        \\@define-color error_color {s};
        \\
        \\window, .background {{ background-color: @theme_bg_color; color: @theme_fg_color; }}
        \\headerbar {{ background: {s}; border-bottom: 1px solid {s}; box-shadow: none; }}
        \\button {{ border-radius: {d}px; border: 1px solid {s}; background: {s}; }}
        \\button:hover {{ background: {s}; }}
        \\entry, textview, list {{ background: {s}; color: @theme_fg_color; border-radius: {d}px; }}
        \\selection, *:selected {{ background-color: @theme_selected_bg_color; color: @theme_selected_fg_color; }}
        \\
    , .{
        theme.background,  theme.foreground,              theme.surface,                theme.foreground,
        theme.accent,      util.readableOn(theme.accent), theme.background,             theme.border,
        theme.accent,      theme.warning,                 theme.danger,                 theme.surface,
        theme.border,      cfg.appearance.corner_radius,  theme.border,                 theme.surface_alt,
        theme.surface_alt, theme.surface,                 cfg.appearance.corner_radius,
    });
}
