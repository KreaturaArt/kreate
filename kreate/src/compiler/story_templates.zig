//! kreate's templates of the tool files' schemas (spec §3.7), the same bytes as
//! design/schemas/: a tool file's schema holds every field of its template, with the same
//! types and markers. The package embeds them, as it can't reach design/.

const std = @import("std");

/// A tool file that is a document, and its schema's template.
pub const Template = struct {
    /// The document's path at the story's root.
    path: []const u8,
    schema: []const u8,
};

pub const manifest: Template = .{ .path = "story.ziggy", .schema = story_schema };
pub const cast: Template = .{ .path = "cast.ziggy", .schema = cast_schema };
pub const all = [_]Template{ manifest, cast };

const story_schema =
    \\$ = Story
    \\
    \\/// The manifest, story.ziggy at a story's root (spec §3.7.1): what story tags say
    \\/// badly. Title and author stay story tags at the top of story.krt.
    \\struct Story {
    \\    /// kreate: area
    \\    /// Where a stand-alone reader starts. Without it, the first area of story.krt, or
    \\    /// of the single file.
    \\    start: ?bytes,
    \\    /// The languages the story ships, as codes: "en", "de", "de_AT". The first is the
    \\    /// source language.
    \\    languages: []bytes,
    \\    /// The longest an option title may be, in code points, in every language.
    \\    option_length_max: ?int,
    \\}
    \\
;

const cast_schema =
    \\/// kreate: character
    \\/// The cast, cast.ziggy at a story's root (spec §3.7.2): how each character looks
    \\/// and sounds, keyed by the character's path from the story's root (§3.6.8). Artists
    \\/// own it; the Godot plugin reads it, and the linker checks the scripts' tones
    \\/// against it.
    \\$ = {:}Member
    \\
    \\/// One character's presentation.
    \\struct Member {
    \\    /// The portrait the dialog box shows, as a res:// path.
    \\    portrait: ?bytes,
    \\    /// The colour of the character's bubble and name, as "#rrggbb".
    \\    color: ?bytes,
    \\    /// The voice setting the game plays the character's lines with.
    \\    voice: ?bytes,
    \\    /// The tones the scripts may give the character; each names an animation of
    \\    /// the character's AnimationPlayer.
    \\    tones: []bytes,
    \\}
    \\
;

test "the templates are design/schemas/'s" {
    const io = std.testing.io;
    var directory = try std.Io.Dir.cwd().openDir(io, "../design/schemas", .{});
    defer directory.close(io);
    var buffer: [4096]u8 = undefined;
    for (all) |template| {
        var name_buffer: [64]u8 = undefined;
        const name = try std.fmt.bufPrint(&name_buffer, "{s}-schema", .{template.path});
        const text = try directory.readFile(io, name, &buffer);
        try std.testing.expectEqualStrings(text, template.schema);
    }
}
