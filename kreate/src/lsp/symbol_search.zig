//! Workspace symbols (spec §11.5.7): what the open stories declare, by its name or its path,
//! from the last link of each that worked. What is asked for is letters of a path in their
//! order; what it is called whole comes first, then what starts with it, and of either the
//! shorter path.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const lsp = @import("lsp");
const completions = @import("completions.zig");
const definitions = @import("definitions.zig");
const hovers = @import("hovers.zig");
const limits = @import("limits.zig");
const names = @import("names.zig");
const outlines = @import("outlines.zig");
const Server = @import("server.zig").Server;

const types = lsp.types;
const Allocator = std.mem.Allocator;
const Story = names.Story;

/// A declaration that matches, and how well.
const Match = struct {
    story: u32,
    declaration: u32,
    /// Its full path, which is what the editor shows.
    path: []const u8,
    fit: Fit,

    /// Whether it is to stand before `other`: as they were declared where nothing else tells.
    fn is_before(match: *const Match, other: *const Match) bool {
        if (match.fit != other.fit) return @backingInt(match.fit) < @backingInt(other.fit);
        return match.path.len < other.path.len;
    }
};

const Fit = enum(u8) { whole, start, letters };

/// The declarations that fit `query`, the best first, at most `symbols_max` of them.
pub fn find(server: *Server, query: []const u8) Allocator.Error![]const types.workspace.Symbol {
    const arena = server.request.allocator();
    var matches: std.ArrayList(Match) = try .initCapacity(arena, limits.symbols_max);
    for (0..limits.stories_max) |position| {
        const index: u32 = @intCast(position);
        const story = story_at(server, index) orelse continue;
        try add_matches(server, &story, index, query, &matches);
    }
    var symbols: std.ArrayList(types.workspace.Symbol) =
        try .initCapacity(arena, matches.items.len);
    for (matches.items) |match| {
        const story = story_at(server, match.story).?;
        const meaning: names.Meaning = .{ .declaration = match.declaration };
        const declared = definitions.declared_at(&story, meaning).?;
        const file = try definitions.file_of(server, match.story, &story, declared.file);
        // One that an edit since the link took away is left out.
        const range = file.range_of(server, declared.span) orelse continue;
        const kind = story.linking.tree.declarations[match.declaration].kind;
        symbols.appendAssumeCapacity(.{
            .name = match.path,
            .kind = outlines.kind_of(kind),
            .location = .{ .location = .{ .uri = file.uri, .range = range } },
        });
    }
    return symbols.items;
}

/// The last link that worked of the open story at `index`.
fn story_at(server: *Server, index: u32) ?Story {
    if (!server.stories.is_open[index]) return null;
    const link = server.stories.stories[index].linked orelse return null;
    server.sink = .init(server.stories.scratch.diagnostics);
    return .of(link, server.request.allocator(), &server.sink);
}

fn add_matches(
    server: *Server,
    story: *const Story,
    index: u32,
    query: []const u8,
    matches: *std.ArrayList(Match),
) Allocator.Error!void {
    const tree = &story.linking.tree;
    const arena = server.request.allocator();
    for (tree.declarations, 0..) |declaration, position| {
        switch (declaration.kind) {
            .parameter, .actor, .answer => continue,
            else => {},
        }
        const name = tree.strings.get(declaration.name);
        if (name.len == 0) continue;
        const before = server.request.end_index;
        const number: u32 = @intCast(position);
        const path = try std.fmt.allocPrint(arena, "{f}", .{hovers.path_of(tree, number)});
        const is_kept = if (fit_of(name, path, query)) |fit| keep(matches, .{
            .story = index,
            .declaration = number,
            .path = path,
            .fit = fit,
        }) else false;
        // The path of one that isn't kept is given back.
        if (!is_kept) server.request.end_index = before;
    }
}

fn fit_of(name: []const u8, path: []const u8, query: []const u8) ?Fit {
    const is_whole = std.ascii.eqlIgnoreCase;
    if (is_whole(name, query) or is_whole(path, query)) return .whole;
    const starts_with = std.ascii.startsWithIgnoreCase;
    if (starts_with(name, query) or starts_with(path, query)) return .start;
    return if (completions.matches(path, query)) .letters else null;
}

/// Puts `match` in its place in the list, whose last gives way when it is full. Whether it is
/// in the list.
fn keep(matches: *std.ArrayList(Match), match: Match) bool {
    assert(matches.capacity >= limits.symbols_max);
    const items = matches.items;
    const position = for (items, 0..) |*other, index| {
        if (match.is_before(other)) break index;
    } else items.len;
    if (position == limits.symbols_max) return false;
    if (items.len == limits.symbols_max) _ = matches.pop();
    matches.insertAssumeCapacity(position, match);
    return true;
}

test "a match goes where it belongs, and the last gives way" {
    const gpa = std.testing.allocator;
    var matches: std.ArrayList(Match) = try .initCapacity(gpa, limits.symbols_max);
    defer matches.deinit(gpa);
    const letters: [limits.symbols_max + 2]u8 = @splat('a');
    const path: []const u8 = &letters;
    for (0..limits.symbols_max + 1) |shorter| {
        const kept = keep(&matches, .{
            .story = 0,
            .declaration = @intCast(shorter),
            .path = path[shorter..],
            .fit = .letters,
        });
        try std.testing.expect(kept);
    }
    try std.testing.expectEqual(limits.symbols_max, matches.items.len);
    try std.testing.expectEqual(limits.symbols_max, matches.items[0].declaration);
    const cases = [_]struct { Fit, []const u8, ?u32 }{
        .{ .letters, path, null }, .{ .letters, "a", 0 }, .{ .whole, path, 0 }, .{ .start, "a", 1 },
    };
    for (cases) |case| {
        const fit, const name, const place = case;
        const kept = keep(&matches, .{ .story = 1, .declaration = 0, .path = name, .fit = fit });
        try std.testing.expectEqual(place != null, kept);
        if (place) |at| try std.testing.expectEqual(1, matches.items[at].story);
    }
}
