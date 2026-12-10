//! Line-delimited JSON control protocol over a Unix socket.
//! Used by `kairo ctl`, the settings app and the compositor.

const std = @import("std");
const util = @import("util.zig");

pub const Request = struct {
    cmd: []const u8,
    arg: ?[]const u8 = null,
};

pub const Response = struct {
    ok: bool,
    message: []const u8 = "",
};

pub const RequestOwned = struct {
    arena: std.heap.ArenaAllocator,
    value: Request,
    pub fn deinit(self: *RequestOwned) void {
        self.arena.deinit();
    }
};

pub fn encode(alloc: std.mem.Allocator, req: Request) ![]u8 {
    var out = std.ArrayList(u8).init(alloc);
    errdefer out.deinit();
    try std.json.stringify(req, .{}, out.writer());
    try out.append('\n');
    return out.toOwnedSlice();
}

pub fn decodeRequest(alloc: std.mem.Allocator, line: []const u8) !RequestOwned {
    var arena = std.heap.ArenaAllocator.init(alloc);
    errdefer arena.deinit();
    const trimmed = std.mem.trim(u8, line, " \t\r\n");
    if (trimmed.len == 0) return error.EmptyRequest;
    const req = try std.json.parseFromSliceLeaky(Request, arena.allocator(), trimmed, .{ .ignore_unknown_fields = true, .allocate = .alloc_always });
    if (req.cmd.len == 0 or req.cmd.len > 64) return error.InvalidRequest;
    return .{ .arena = arena, .value = req };
}

pub fn encodeResponse(alloc: std.mem.Allocator, res: Response) ![]u8 {
    var out = std.ArrayList(u8).init(alloc);
    errdefer out.deinit();
    try std.json.stringify(res, .{}, out.writer());
    try out.append('\n');
    return out.toOwnedSlice();
}

fn checkSocketPath(path: []const u8) !void {
    if (path.len == 0 or path.len >= 100) return error.SocketPathTooLong;
}

/// Send one request and read one response. The caller owns both buffers.
pub fn request(alloc: std.mem.Allocator, socket_path: []const u8, req: Request) !Response {
    try checkSocketPath(socket_path);
    var stream = try std.net.connectUnixSocket(socket_path);
    defer stream.close();

    const payload = try encode(alloc, req);
    defer alloc.free(payload);
    try stream.writeAll(payload);

    var buf = std.ArrayList(u8).init(alloc);
    defer buf.deinit();
    var chunk: [4096]u8 = undefined;
    while (true) {
        const n = try stream.read(&chunk);
        if (n == 0) break;
        try buf.appendSlice(chunk[0..n]);
        if (std.mem.indexOfScalar(u8, buf.items, '\n') != null) break;
        if (buf.items.len > 64 * 1024) return error.ResponseTooLarge;
    }
    const line = std.mem.trim(u8, buf.items, " \t\r\n");
    if (line.len == 0) return error.EmptyResponse;
    const parsed = try std.json.parseFromSlice(Response, alloc, line, .{ .ignore_unknown_fields = true, .allocate = .alloc_always });
    defer parsed.deinit();
    return .{ .ok = parsed.value.ok, .message = try alloc.dupe(u8, parsed.value.message) };
}

pub const Socket = struct {
    path: []u8,
    listener: std.net.Server,

    pub fn open(alloc: std.mem.Allocator, path: []const u8) !Socket {
        try checkSocketPath(path);
        if (std.net.connectUnixSocket(path)) |live| {
            live.close();
            return error.AlreadyRunning;
        } else |_| {
            std.fs.deleteFileAbsolute(path) catch {};
        }
        const addr = try std.net.Address.initUnix(path);
        const listener = try addr.listen(.{});
        return .{ .path = try alloc.dupe(u8, path), .listener = listener };
    }

    pub fn close(self: *Socket, alloc: std.mem.Allocator) void {
        self.listener.deinit();
        std.fs.deleteFileAbsolute(self.path) catch {};
        alloc.free(self.path);
    }

    /// Read one newline-terminated request. Caller closes the connection.
    pub fn readRequest(self: *Socket, alloc: std.mem.Allocator) !struct { conn: std.net.Server.Connection, line: []u8 } {
        const conn = try self.listener.accept();
        errdefer conn.stream.close();
        var buf = std.ArrayList(u8).init(alloc);
        errdefer buf.deinit();
        var chunk: [4096]u8 = undefined;
        while (true) {
            const n = try conn.stream.read(&chunk);
            if (n == 0) break;
            try buf.appendSlice(chunk[0..n]);
            if (std.mem.indexOfScalar(u8, buf.items, '\n') != null) break;
            if (buf.items.len > 64 * 1024) return error.RequestTooLarge;
        }
        return .{ .conn = conn, .line = try buf.toOwnedSlice() };
    }
};

pub fn reply(alloc: std.mem.Allocator, stream: std.net.Stream, res: Response) void {
    const line = encodeResponse(alloc, res) catch {
        stream.writeAll("{\"ok\":false,\"message\":\"internal error\"}\n") catch {};
        return;
    };
    defer alloc.free(line);
    stream.writeAll(line) catch {};
}
