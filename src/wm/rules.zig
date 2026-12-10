const std = @import("std");

/// Glob matcher supporting `*` (any run) and `?` (one character).
pub fn glob(pattern: []const u8, text: []const u8) bool {
    var p: usize = 0;
    var t: usize = 0;
    var star: ?usize = null;
    var mark: usize = 0;
    while (t < text.len) {
        if (p < pattern.len and (pattern[p] == '?' or pattern[p] == text[t])) {
            p += 1;
            t += 1;
        } else if (p < pattern.len and pattern[p] == '*') {
            star = p;
            p += 1;
            mark = t;
        } else if (star) |s| {
            p = s + 1;
            mark += 1;
            t = mark;
        } else {
            return false;
        }
    }
    while (p < pattern.len and pattern[p] == '*') p += 1;
    return p == pattern.len;
}

pub const Rule = struct {
    app_id: ?[]const u8 = null,
    title: ?[]const u8 = null,
    float: bool = false,
    workspace: ?u8 = null,
    fullscreen: bool = false,
};

pub fn matches(rule: Rule, app_id: []const u8, title: []const u8) bool {
    if (rule.app_id) |pattern| {
        if (!glob(pattern, app_id)) return false;
    }
    if (rule.title) |pattern| {
        if (!glob(pattern, title)) return false;
    }
    return true;
}

/// Last matching rule wins, so later entries can override earlier ones.
pub fn resolve(rules: []const Rule, app_id: []const u8, title: []const u8) ?Rule {
    var found: ?Rule = null;
    for (rules) |rule| {
        if (matches(rule, app_id, title)) found = rule;
    }
    return found;
}
