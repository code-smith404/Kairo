const std = @import("std");
const kairo = @import("kairo");
const testing = std.testing;

// The bar's drawing and state logic is ordinary unit-testable code.
comptime {
    _ = @import("bar/font.zig");
    _ = @import("bar/canvas.zig");
    _ = @import("bar/state.zig");
}

fn testArena() std.heap.ArenaAllocator {
    return std.heap.ArenaAllocator.init(testing.allocator);
}

fn overlaps(a: kairo.layout.Rect, b: kairo.layout.Rect) bool {
    return a.x < b.right() and b.x < a.right() and a.y < b.bottom() and b.y < a.bottom();
}

test "tile layout partitions the inner area without overlaps" {
    var arena = testArena();
    defer arena.deinit();
    const a = arena.allocator();
    const area = kairo.layout.Rect{ .x = 0, .y = 0, .w = 1600, .h = 900 };
    const state = kairo.layout.State{ .kind = .tile, .main_factor = 0.6, .master_count = 1 };
    const gaps = kairo.layout.Gaps{ .inner = 8, .outer = 8 };

    for (0..7) |n| {
        const rects = try kairo.layout.compute(a, state, n, area, gaps);
        try testing.expectEqual(n, rects.len);
        for (rects, 0..) |rect, i| {
            try testing.expect(rect.w >= 1 and rect.h >= 1);
            try testing.expect(rect.x >= 0 and rect.y >= 0);
            try testing.expect(rect.right() <= area.w and rect.bottom() <= area.h);
            for (rects[i + 1 ..]) |other| {
                try testing.expect(!overlaps(rect, other));
            }
        }
    }
}

test "tile layout respects the master factor and gaps" {
    var arena = testArena();
    defer arena.deinit();
    const a = arena.allocator();
    const area = kairo.layout.Rect{ .x = 0, .y = 0, .w = 1000, .h = 700 };
    const gaps = kairo.layout.Gaps{ .inner = 10, .outer = 10 };
    const state = kairo.layout.State{ .kind = .tile, .main_factor = 0.5, .master_count = 1 };
    const rects = try kairo.layout.compute(a, state, 2, area, gaps);
    try testing.expectEqual(@as(i32, 10), rects[0].x);
    try testing.expectEqual(@as(i32, 10), rects[0].y);
    try testing.expect(rects[0].right() < rects[1].x);
    try testing.expectEqual(@as(i32, 10), rects[1].x - rects[0].right());
}

test "monocle gives every window the full inner area" {
    var arena = testArena();
    defer arena.deinit();
    const a = arena.allocator();
    const area = kairo.layout.Rect{ .x = 100, .y = 50, .w = 800, .h = 600 };
    const gaps = kairo.layout.Gaps{ .inner = 4, .outer = 12 };
    const rects = try kairo.layout.compute(a, .{ .kind = .monocle }, 3, area, gaps);
    try testing.expectEqual(@as(usize, 3), rects.len);
    for (rects) |rect| {
        try testing.expectEqual(@as(i32, 112), rect.x);
        try testing.expectEqual(@as(i32, 62), rect.y);
        try testing.expectEqual(@as(i32, 800 - 24), rect.w);
        try testing.expectEqual(@as(i32, 600 - 24), rect.h);
    }
}

test "grid and dwindle stay inside the output" {
    var arena = testArena();
    defer arena.deinit();
    const a = arena.allocator();
    const area = kairo.layout.Rect{ .x = 0, .y = 0, .w = 1366, .h = 768 };
    const gaps = kairo.layout.Gaps{ .inner = 6, .outer = 6 };
    for ([_]kairo.layout.Kind{ .grid, .dwindle, .fair, .deck }) |kind| {
        for (1..10) |n| {
            const rects = try kairo.layout.compute(a, .{ .kind = kind }, n, area, gaps);
            try testing.expectEqual(n, rects.len);
            for (rects) |rect| {
                try testing.expect(rect.w >= 1 and rect.h >= 1);
                try testing.expect(rect.x >= 0 and rect.y >= 0);
                try testing.expect(rect.right() <= area.w and rect.bottom() <= area.h);
            }
        }
    }
}

test "scroller extends horizontally and honours the scroll position" {
    var arena = testArena();
    defer arena.deinit();
    const a = arena.allocator();
    const area = kairo.layout.Rect{ .x = 0, .y = 0, .w = 1200, .h = 800 };
    const gaps = kairo.layout.Gaps{ .inner = 0, .outer = 0 };
    const first = try kairo.layout.compute(a, .{ .kind = .scroller, .scroller_index = 0 }, 5, area, gaps);
    const second = try kairo.layout.compute(a, .{ .kind = .scroller, .scroller_index = 2 }, 5, area, gaps);
    try testing.expect(second[0].x < first[0].x);
    try testing.expectEqual(first[0].w, second[0].w);
    try testing.expectEqual(@as(i32, 800), first[0].h);
}

test "layout cycles through every kind" {
    var kind = kairo.layout.Kind.tile;
    var seen: usize = 0;
    for (0..7) |_| {
        kind = kind.next();
        seen += 1;
    }
    try testing.expectEqual(@as(usize, 7), seen);
    try testing.expectEqual(kairo.layout.Kind.tile, kind);
    try testing.expectEqual(kairo.layout.Kind.dwindle, kairo.layout.Kind.parse("DWINDLE").?);
    try testing.expectEqual(@as(?kairo.layout.Kind, null), kairo.layout.Kind.parse("nope"));
}

test "tags view, toggle, move and cycle" {
    var tags = kairo.tags.TagSet{};
    try testing.expect(tags.isVisible(0));
    tags.view(2, 9);
    try testing.expect(tags.isVisible(2));
    try testing.expect(!tags.isVisible(0));
    try testing.expectEqual(@as(usize, 0), tags.previousIndex());

    try testing.expectEqual(@as(usize, 3), tags.next(9));
    try testing.expectEqual(@as(usize, 1), tags.prev(9));
    tags.view(8, 9);
    try testing.expectEqual(@as(usize, 0), tags.next(9)); // wraps to the first workspace
    tags.view(2, 9);

    tags.toggleView(4, 9);
    try testing.expect(tags.isVisible(2) and tags.isVisible(4));
    tags.toggleView(2, 9);
    try testing.expect(!tags.isVisible(2));

    tags.view(2, 9);
    tags.moveWindowTo(2, 5, 9);
    try testing.expect(tags.isOccupied(5));
    try testing.expect(!tags.isOccupied(2));
    try testing.expectEqual(@as(usize, 2), tags.currentIndex());
}

test "keybinding parsing accepts synonyms and rejects junk" {
    const mods = try kairo.keys.Mods.parse("super+SHIFT");
    try testing.expect(mods.logo and mods.shift and !mods.ctrl);

    const alt = try kairo.keys.Mods.parse("mod1, control");
    try testing.expect(alt.alt and alt.ctrl);
    try testing.expectError(error.UnknownModifier, kairo.keys.Mods.parse("hyper"));

    const named = try kairo.keys.KeySpec.parse("Return");
    try testing.expectEqualStrings("Return", named.name);
    const code = try kairo.keys.KeySpec.parse("code:24");
    try testing.expectEqual(@as(u32, 24), code.code);
    try testing.expectError(error.InvalidKeyCode, kairo.keys.KeySpec.parse("code:0"));

    try testing.expectEqual(kairo.keys.Action.spawn, kairo.keys.Action.parse("exec").?);
    try testing.expectEqual(kairo.keys.Action.workspace, kairo.keys.Action.parse("view").?);
    try testing.expectEqual(@as(?kairo.keys.Action, null), kairo.keys.Action.parse("bogus"));
}

test "duplicate shortcuts are detected across synonyms" {
    const bindings = [_]kairo.keys.Binding{
        .{ .mods = "super", .key = "Return", .action = "spawn", .arg = "foot" },
        .{ .mods = "logo", .key = "Return", .action = "launcher" },
    };
    const dup = kairo.keys.findDuplicate(&bindings).?;
    try testing.expectEqual(@as(usize, 0), dup.first);
    try testing.expectEqual(@as(usize, 1), dup.second);
}

test "window rules use glob matching and last match wins" {
    try testing.expect(kairo.rules.glob("org.gnome.*", "org.gnome.Nautilus"));
    try testing.expect(kairo.rules.glob("?oot", "foot"));
    try testing.expect(!kairo.rules.glob("foot", "footnote"));

    const rules = [_]kairo.rules.Rule{
        .{ .app_id = "pavucontrol", .float = true },
        .{ .app_id = "pavu*", .float = false, .workspace = 4 },
    };
    const found = kairo.rules.resolve(&rules, "pavucontrol", "Volume").?;
    try testing.expectEqual(false, found.float);
    try testing.expectEqual(@as(?u8, 4), found.workspace);
    try testing.expectEqual(@as(?kairo.rules.Rule, null), kairo.rules.resolve(&rules, "firefox", "Mozilla"));
}

test "default config validates and round-trips through JSON" {
    var arena = testArena();
    defer arena.deinit();
    const a = arena.allocator();
    const cfg = kairo.config.Config{};
    const errors = try kairo.config.validate(a, cfg);
    try testing.expectEqual(@as(usize, 0), errors.len);

    const json = try kairo.config.toJson(a, cfg);
    const parsed = try kairo.config.parse(a, json);
    const again = try kairo.config.toJson(a, parsed);
    try testing.expectEqualStrings(json, again);
    try testing.expectEqualStrings("kairo-ink", parsed.appearance.theme);
}

test "invalid config values are reported with specific messages" {
    var arena = testArena();
    defer arena.deinit();
    const a = arena.allocator();
    var cfg = kairo.config.Config{};
    cfg.appearance.accent = "blue";
    cfg.appearance.gaps = 900;
    cfg.workspaces.count = 0;
    cfg.bar.position = "sideways";
    const errors = try kairo.config.validate(a, cfg);
    try testing.expect(errors.len >= 4);
    var found_accent = false;
    for (errors) |message| {
        if (std.mem.indexOf(u8, message, "appearance.accent") != null) found_accent = true;
    }
    try testing.expect(found_accent);
}

test "config save writes atomically, backs up and preserves unknown top-level keys" {
    var arena = testArena();
    defer arena.deinit();
    const a = arena.allocator();

    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir_path = try tmp.dir.realpathAlloc(a, ".");
    const path = try std.fs.path.join(a, &.{ dir_path, "config.json" });

    try kairo.util.writeAtomic(path, "{\"version\":1,\"future_section\":{\"x\":1}}\n");
    var cfg = kairo.config.Config{};
    cfg.appearance.theme = "kairo-ember";
    const first = try kairo.config.saveFile(a, path, cfg, .{});
    try testing.expect(!first.created);
    try testing.expect(first.backup_path != null);

    const saved = try kairo.util.readFile(a, path, 1024 * 1024);
    try testing.expect(std.mem.indexOf(u8, saved, "future_section") != null);
    try testing.expect(std.mem.indexOf(u8, saved, "kairo-ember") != null);

    const reloaded = try kairo.config.loadFile(a, path);
    try testing.expectEqualStrings("kairo-ember", reloaded.appearance.theme);

    const second = try kairo.config.saveFile(a, path, reloaded, .{});
    try testing.expect(second.backup_path != null);
}

test "theme generation produces complete rofi and gtk files" {
    var arena = testArena();
    defer arena.deinit();
    const a = arena.allocator();
    const theme = kairo.theme.builtins[0];
    var cfg = kairo.config.Config{};
    kairo.theme.apply(&cfg, theme);
    try testing.expectEqualStrings(theme.accent, cfg.appearance.accent);
    try testing.expectEqualStrings(theme.background, cfg.appearance.background);

    const rofi = try kairo.theme.rofiRasi(a, theme, cfg);
    try testing.expect(std.mem.indexOf(u8, rofi, theme.accent) != null);
    try testing.expect(std.mem.indexOf(u8, rofi, "{s}") == null);
    try testing.expect(std.mem.indexOf(u8, rofi, "element selected") != null);

    const gtk = try kairo.theme.gtkCss(a, theme, cfg);
    try testing.expect(std.mem.indexOf(u8, gtk, "@define-color") != null);
    try testing.expect(std.mem.indexOf(u8, gtk, theme.background) != null);
    try testing.expect(std.mem.indexOf(u8, gtk, "{s}") == null);

    const themes = try kairo.theme.all(a, null);
    try testing.expect(themes.len >= 3);
}

test "colour helpers normalise and pick readable ink" {
    try testing.expect(kairo.util.isHexColor("#7aa2f7"));
    try testing.expect(kairo.util.isHexColor("#abc"));
    try testing.expect(!kairo.util.isHexColor("7aa2f7"));
    try testing.expect(!kairo.util.isHexColor("#12345"));
    const short = try kairo.util.normalizeHex(testing.allocator, "#ABC");
    defer testing.allocator.free(short);
    try testing.expectEqualStrings("#aabbcc", short);
    try testing.expectEqualStrings("#111318", kairo.util.readableOn("#f6f2ea"));
    try testing.expectEqualStrings("#ffffff", kairo.util.readableOn("#0e1116"));
    try testing.expect(kairo.util.contrastRatio("#000000", "#ffffff") > 20.0);
}

test "ipc messages round-trip and reject empty requests" {
    var arena = testArena();
    defer arena.deinit();
    const a = arena.allocator();
    const encoded = try kairo.ipc.encode(a, .{ .cmd = "workspace", .arg = "3" });
    try testing.expect(std.mem.endsWith(u8, encoded, "\n"));
    var decoded = try kairo.ipc.decodeRequest(a, encoded);
    defer decoded.deinit();
    try testing.expectEqualStrings("workspace", decoded.value.cmd);
    try testing.expectEqualStrings("3", decoded.value.arg.?);
    try testing.expectError(error.EmptyRequest, kairo.ipc.decodeRequest(a, "  \n"));

    const response = try kairo.ipc.encodeResponse(a, .{ .ok = true, .message = "pong" });
    try testing.expect(std.mem.indexOf(u8, response, "\"pong\"") != null);
}
