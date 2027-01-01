//! What a console played, as rows for a tool that draws it (spec §11.6.3): what the console
//! (console.zig) writes as text, each with its parts, its spans, and its place in the script.
//! A tool gives the console a page, and reads it between two commands. A session that is
//! played again fills an emptied page.
//!
//! It is all in the page's own fixed buffers: once one is full, the older half of the rows goes.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const limits = @import("core").limits;
const output_module = @import("output.zig");
const story_module = @import("story.zig");

const Output = output_module.Output;
const Range = compiler.unit.unit_tables.Range;
const Span = output_module.Span;
const Story = story_module.Story;
const Table = compiler.story_cue_table.Table;
pub const Place = compiler.story_cue_table.Place;
const none = output_module.none;

pub const rows_max = 8 * 1024;
pub const bytes_max = 1024 * 1024;
const spans_max = 8 * 1024;
/// A row's bytes: the longest are a line's, with its tags and the newline after each.
pub const row_bytes_max = (limits.tags_per_line_max + 4) * 4 * (limits.text_value_bytes_max + 1);

comptime {
    // Half of a full page always has room for one more row.
    assert(2 * row_bytes_max <= bytes_max / 2);
    assert(output_module.line_marks_max <= spans_max / 2);
}

pub const Kind = enum(u8) {
    /// The title of the option that was picked. Like `turn` it begins one of the turns that
    /// `back` counts.
    pick,
    /// Another command that moves a run, as it is typed.
    turn,
    /// A command that sets something, as it is typed.
    setting,
    line,
    /// A line beside the run (§8.8).
    bark,
    /// An extern routine with its arguments, `pay(3)`.
    call,
    /// The one that the run waits on.
    wait,
    /// A run finished.
    ended,
    /// A run found nothing left in the area that the text names.
    ran_out,
    /// What the console says of a command, or a run-time error of the story's.
    remark,
    /// What a tool has the console answer to a command that plays nothing, such as `print`. The
    /// console adds none.
    answer,
    /// A value that a tool adds below a turn: the name is the expression that has it. The
    /// console adds none.
    watch,

    pub fn is_turn(kind: Kind) bool {
        return kind == .pick or kind == .turn;
    }
};

/// The parts of a row's text, each empty for a row that has none.
pub const Parts = struct {
    text: []const u8 = "",
    /// The speaker's path, and the name that is shown.
    speaker: []const u8 = "",
    name: []const u8 = "",
    tone: []const u8 = "",
    /// Each with a newline after it.
    tags: []const u8 = "",
};

const parts_count = @typeInfo(Parts).@"struct".field_names.len;

pub const Row = struct {
    kind: Kind,
    /// Whether the next line continues this one (§9.3).
    glue: bool,
    /// How many turns were done before it: for a turn's own row, without that turn.
    turns_before: u32,
    /// Where the line, the option, the area or the routine is written.
    place: ?Place,
    bytes_start: u32,
    /// How long the parts are, which stand one after the other.
    lengths: [parts_count]u32,
    spans_start: u32,
    spans_count: u32,
};

/// It is large: a tool makes one in place, and empties it with `clear`.
pub const Page = struct {
    rows: [rows_max]Row,
    rows_count: u32,
    bytes: [bytes_max]u8,
    bytes_count: u32,
    spans: [spans_max]Span,
    spans_count: u32,
    turns_count: u32,
    /// Rows went, as there were too many.
    is_cut: bool,

    pub fn clear(page: *Page) void {
        page.rows_count = 0;
        page.bytes_count = 0;
        page.spans_count = 0;
        page.turns_count = 0;
        page.is_cut = false;
    }

    pub fn list(page: *const Page) []const Row {
        return page.rows[0..page.rows_count];
    }

    /// The parts of one of the page's rows: they hold until a row is added.
    pub fn parts_of(page: *const Page, row: *const Row) Parts {
        var parts: Parts = .{};
        var start = row.bytes_start;
        inline for (@typeInfo(Parts).@"struct".field_names, 0..) |name, index| {
            @field(parts, name) = page.bytes[start..][0..row.lengths[index]];
            start += row.lengths[index];
        }
        assert(start <= page.bytes_count);
        return parts;
    }

    pub fn spans_of(page: *const Page, row: *const Row) []const Span {
        return page.spans[row.spans_start..][0..row.spans_count];
    }

    /// Adds a row, of which each part is cut to what a row may have.
    pub fn add(page: *Page, kind: Kind, place: ?Place, parts: *const Parts) void {
        page.add_row(kind, place, parts, &.{}, false);
    }

    fn add_row(
        page: *Page,
        kind: Kind,
        place: ?Place,
        parts: *const Parts,
        spans: []const Span,
        glue: bool,
    ) void {
        page.make_room(@intCast(spans.len));
        const row = &page.rows[page.rows_count];
        row.* = .{
            .kind = kind,
            .glue = glue,
            .turns_before = page.turns_count,
            .place = place,
            .bytes_start = page.bytes_count,
            .lengths = undefined,
            .spans_start = page.spans_count,
            .spans_count = @intCast(spans.len),
        };
        inline for (@typeInfo(Parts).@"struct".field_names, 0..) |name, index| {
            const part = @field(parts, name);
            const kept = part[0..@min(part.len, row_bytes_max / parts_count)];
            @memcpy(page.bytes[page.bytes_count..][0..kept.len], kept);
            row.lengths[index] = @intCast(kept.len);
            page.bytes_count += @intCast(kept.len);
        }
        @memcpy(page.spans[page.spans_count..][0..spans.len], spans);
        page.spans_count += @intCast(spans.len);
        page.rows_count += 1;
        page.turns_count += @intFromBool(kind.is_turn());
    }

    /// The line `index` of an output, in the story that printed it.
    pub fn add_line(
        page: *Page,
        story: *const Story,
        output: *const Output,
        index: u32,
        kind: Kind,
    ) void {
        assert(kind == .line or kind == .bark);
        const line = &output.lines[index];
        var tags_buffer: [row_bytes_max / parts_count]u8 = undefined;
        var tags: std.Io.Writer = .fixed(&tags_buffer);
        for (output.tags[line.tags.start..][0..line.tags.count]) |tag| {
            // The tags that don't fit are left out, as the story's own come with the first line.
            tags.print("{s}\n", .{output.text_of(tag)}) catch break;
        }
        var path_buffer: [Path.bytes_max]u8 = undefined;
        const speaker = speaker_of(story, line.speaker, &path_buffer);
        const name = output.text_of(line.speaker_name);
        page.add_row(kind, place_of(story, line.message), &.{
            .text = output.text_of(line.text),
            .speaker = speaker,
            .name = if (name.len > 0) name else speaker,
            .tone = line.tone,
            .tags = tags.buffered(),
        }, output.spans[line.spans.start..][0..line.spans.count], line.glue);
    }

    /// Lets the older half of the rows go if one more might not fit.
    fn make_room(page: *Page, spans_more: u32) void {
        assert(spans_more <= spans_max / 2);
        const fits = page.rows_count < rows_max and
            page.bytes_count + row_bytes_max <= bytes_max and
            page.spans_count + spans_more <= spans_max;
        if (fits) return;
        assert(page.rows_count > 1);
        var first = page.rows_count / 2;
        // Long rows at the end may need more than the older half to go.
        for (page.rows[first .. page.rows_count - 1]) |row| {
            const bytes_left = page.bytes_count - row.bytes_start;
            const spans_left = page.spans_count - row.spans_start;
            if (bytes_left <= bytes_max / 2 and spans_left <= spans_max / 2) break;
            first += 1;
        }
        page.drop(first);
        assert(page.bytes_count + row_bytes_max <= bytes_max);
        assert(page.spans_count + spans_more <= spans_max);
    }

    /// Lets the rows before `first` go.
    fn drop(page: *Page, first: u32) void {
        assert(first > 0 and first < page.rows_count);
        const bytes_gone = page.rows[first].bytes_start;
        const spans_gone = page.rows[first].spans_start;
        const rows = page.rows[first..page.rows_count];
        for (rows) |*row| {
            row.bytes_start -= bytes_gone;
            row.spans_start -= spans_gone;
        }
        @memmove(page.rows[0..rows.len], rows);
        const bytes = page.bytes[bytes_gone..page.bytes_count];
        @memmove(page.bytes[0..bytes.len], bytes);
        const spans = page.spans[spans_gone..page.spans_count];
        @memmove(page.spans[0..spans.len], spans);
        page.rows_count = @intCast(rows.len);
        page.bytes_count = @intCast(bytes.len);
        page.spans_count = @intCast(spans.len);
        page.is_cut = true;
    }
};

const Path = compiler.story_state_keys.Path;

/// The path of a speaker's character, or empty for narration.
fn speaker_of(story: *const Story, speaker: u32, buffer: *[Path.bytes_max]u8) []const u8 {
    if (speaker == none) return "";
    const tree = &story.linked.tree;
    const path: Path = .of(tree, story.linked.tables.characters[speaker].declaration.to_int());
    var writer: std.Io.Writer = .fixed(buffer);
    // A path fits `Path.bytes_max`.
    path.write(tree, &writer) catch unreachable;
    return writer.buffered();
}

/// Where a message is written.
pub fn place_of(story: *const Story, message: u32) Place {
    const table: Table = .{ .linked = story.linked };
    return table.position_place(story.linked.tables.messages[message].position);
}

/// Where the option at `place` of the menu that waits is written.
pub fn option_place(story: *const Story, place: u32) Place {
    const table: Table = .{ .linked = story.linked };
    const record = story.offered()[place].option;
    return table.position_place(story.linked.tables.options[record].position);
}

pub fn place_of_declaration(story: *const Story, declaration: u32) Place {
    const table: Table = .{ .linked = story.linked };
    return table.declaration_place(declaration);
}

const testing = std.testing;

test "a page that is full keeps its newest rows" {
    const page = try testing.allocator.create(Page);
    defer testing.allocator.destroy(page);
    page.clear();
    const text: [row_bytes_max / parts_count]u8 = @splat('a');
    const marks = [_]Span{.{ .start = 0, .end = 1, .style = "" }};
    for ([_]u32{ 2 * rows_max, 400 }, [_]usize{ 3, text.len }) |count, len| {
        page.clear();
        for (0..count) |index| {
            var buffer: [16]u8 = undefined;
            const name = std.fmt.bufPrint(&buffer, "{d}", .{index}) catch unreachable;
            const kind: Kind = if (index % 10 == 0) .pick else .line;
            const parts: Parts = .{ .text = text[0..len], .name = name };
            page.add_row(kind, null, &parts, if (kind == .line) &marks else &.{}, false);
        }
        try testing.expect(page.is_cut);
        try testing.expectEqual((count + 9) / 10, page.turns_count);
        const first = count - page.rows_count;
        for (page.list(), first..) |*row, index| {
            var buffer: [16]u8 = undefined;
            const name = std.fmt.bufPrint(&buffer, "{d}", .{index}) catch unreachable;
            const parts = page.parts_of(row);
            try testing.expectEqualStrings(name, parts.name);
            try testing.expectEqual(len, parts.text.len);
            try testing.expectEqual((index + 9) / 10, row.turns_before);
            try testing.expectEqual(@intFromBool(index % 10 != 0), page.spans_of(row).len);
        }
    }
}
