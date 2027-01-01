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
pub const snippets: Template = .{ .path = "snippets.ziggy", .schema = snippets_schema };
/// The manifest first, as it says the language of the others.
pub const all = [_]Template{ manifest, cast, snippets };
/// The lock file of line IDs (spec §3.7.4). `kreate lines` writes it and its schema, and the
/// link reads neither as a tool file.
pub const lines: Template = .{ .path = "l10n/lines.ziggy", .schema = lines_schema };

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

const snippets_schema =
    \\$ = []Snippet
    \\
    \\/// The writers' snippets, snippets.ziggy at a story's root (spec §3.7.5): pieces of script
    \\/// that the editors offer. No script reads them, and they are no part of the built story.
    \\struct Snippet {
    \\    /// What the editors list it as: "Greeting".
    \\    title: bytes,
    \\    /// The group it is listed in, such as "Shops". Without one it stands by itself.
    \\    group: ?bytes,
    \\    /// The lines to insert, as they stand at the start of a line: an editor moves them in as
    \\    /// far as the line they go to.
    \\    text: bytes,
    \\}
    \\
;

const lines_schema =
    \\$ = Lines
    \\
    \\/// The lock file, l10n/lines.ziggy (spec §3.7.4, §10.2), written by `kreate lines`.
    \\/// Never edit it by hand.
    \\struct Lines {
    \\    lines: []Line,
    \\    declarations: []Declaration,
    \\    /// A fingerprint per entry of every data file that has a language overlay, so the
    \\    /// overlay's grammar units turn fuzzy when their source changes (spec §10.1.7).
    \\    sources: []Source,
    \\
    \\    /// One line ID: a text line, title, name line, data text or plural field, or a
    \\    /// translated tag.
    \\    struct Line {
    \\        id: bytes,
    \\        /// The path of the cue, option, character, function, routine or data entry
    \\        /// that holds the line; empty for the story's own tags.
    \\        owner: bytes,
    \\        /// The line's place within its owner, from 1; null once retired.
    \\        place: ?int,
    \\        /// The source text's fingerprint; null once retired.
    \\        fingerprint: ?bytes,
    \\        state: State,
    \\        /// The fingerprints of older texts that still count, the oldest first: every edit
    \\        /// since was marked as needing no new translation (`kreate lines --minor`).
    \\        older: []bytes,
    \\        /// The owner the ID moved from, when its owner was moved (spec §10.2.3).
    \\        moved_from: ?bytes,
    \\    }
    \\
    \\    /// A declaration the engine sees: a character, a prop or a `happen` item of a
    \\    /// .krt enum. A character's ID is its name line's ID.
    \\    struct Declaration {
    \\        id: bytes,
    \\        path: bytes,
    \\        kind: Kind,
    \\        /// What a scene holds (a Godot group), or the name the game sends.
    \\        handle: bytes,
    \\        state: State,
    \\    }
    \\
    \\    /// One entry of an overlaid data file, by its data path ("table.nouns.lantern").
    \\    struct Source {
    \\        path: bytes,
    \\        fingerprint: bytes,
    \\    }
    \\
    \\    /// What is new or changed is told by `kreate lines` as it runs, and not kept.
    \\    union State {
    \\        ok,
    \\        retired,
    \\    }
    \\
    \\    union Kind {
    \\        character,
    \\        prop,
    \\        item,
    \\    }
    \\}
    \\
;

test "the templates are design/schemas/'s" {
    const io = std.testing.io;
    var directory = try std.Io.Dir.cwd().openDir(io, "../design/schemas", .{});
    defer directory.close(io);
    var buffer: [4096]u8 = undefined;
    for (all ++ .{lines}) |template| {
        var name_buffer: [64]u8 = undefined;
        const file_name = std.fs.path.basenamePosix(template.path);
        const name = try std.fmt.bufPrint(&name_buffer, "{s}-schema", .{file_name});
        const text = try directory.readFile(io, name, &buffer);
        try std.testing.expectEqualStrings(text, template.schema);
    }
}
