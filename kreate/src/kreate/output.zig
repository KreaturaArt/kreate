//! A step's printed lines (spec §9): each message a `say` row prints, put together from its
//! pieces, with its speaker, tone, tags, spans, pauses and glue, in fixed buffers that a step
//! fills from empty.
//!
//! A line is put together piece by piece, and only the slots that print are worked out: a
//! choice that isn't chosen reads nothing, so it can't fail and keeps no state. When an
//! inline form prints nothing, one space next to it goes too (§9.2). Then the line is
//! trimmed and its runs of spaces become one (§9.1.2): the spans and pauses keep their place
//! in the text through both.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = core.limits;
const runtime = @import("runtime");
const compiler = @import("compiler");
const environment_module = @import("environment.zig");
const variations = @import("variations.zig");

const values = runtime.values;
const operators = runtime.operators;
const evaluate = runtime.evaluate;
const Value = values.Value;
const Heap = values.Heap;
const Target = core.code.Target;
const Opcode = core.code.Opcode;
const Environment = environment_module.Environment;
const Story = environment_module.Story;
const Language = core.Language;
const LineId = compiler.line_lock.Id;
const Linked = compiler.story_linked.Linked;
const TagSchema = @import("kreate_data").schema.Schema;
const Carver = compiler.memory_carver.Carver;
const MessagePiece = compiler.unit.unit_tables.MessagePiece;
const Range = compiler.unit.unit_tables.Range;
const CodeRange = compiler.unit.unit_tables.CodeRange;

pub const none = std.math.maxInt(u32);

/// A step's printed text, at most, and its lines and their tags, spans and pauses. These
/// are the runtime's own sizes, not limits of §13.1: a step that prints more is a run-time
/// error (§13.3.4).
pub const step_bytes_max = 64 * 1024;
pub const step_lines_max = 1024;
pub const step_tags_max = 4 * 1024;
pub const step_marks_max = 1024;
/// A line's spans and pauses, at most.
pub const line_marks_max = 32;

pub const Error = evaluate.Error || error{
    /// More printed in one step than the output holds (§13.3.4).
    OutputFull,
    /// Glue between two speakers' lines (§9.3.3).
    GlueBetweenSpeakers,
    /// A tag with inline logic that fails the tag schema (§13.3.9).
    TagInvalid,
};

/// `{@em: …}` or `{@style(.x): …}`: where it starts and ends in its line's text, and its
/// style's item name, empty for `@em` (§9.1.4).
pub const Span = struct { start: u32, end: u32, style: []const u8 };

/// `{@pause(seconds)}`: where it stands in its line's text (§7).
pub const Pause = struct { at: u32, seconds: f32 };

pub const Line = struct {
    /// Its record in the linked story's messages, which another link numbers anew.
    message: u32,
    /// Its line ID (§10.2), which names its voice take (§10.4); null for a line that the
    /// story's lock file doesn't have yet, and for a story without one.
    line_id: ?LineId,
    /// In the output's bytes.
    text: Range,
    /// The speaker's character record, or `none` for narration.
    speaker: u32,
    /// The speaker's on-screen name, its character's name line worked out (§4.9), in the
    /// output's bytes; empty for narration.
    speaker_name: Range,
    tone: []const u8,
    /// In the output's tags; each tag is its text, in the output's bytes.
    tags: Range,
    spans: Range,
    pauses: Range,
    /// Whether the next printed text continues this line (§9.3).
    glue: bool,
    /// What the host sent with the event that started the line's run or bark (§12.2.4).
    sender: ?u64,
};

pub const Output = struct {
    bytes: []u8,
    lines: []Line,
    tags: []Range,
    spans: []Span,
    pauses: []Pause,
    bytes_count: u32 = 0,
    lines_count: u32 = 0,
    tags_count: u32 = 0,
    spans_count: u32 = 0,
    pauses_count: u32 = 0,
    /// The tags of `tag` rows since the last line, from here on in `tags`: the next line's
    /// (§5.1.2).
    pending_tags: u32 = 0,
    /// The sender of the run or the bark that prints: each line's from here on.
    sender: ?u64 = null,

    /// How much an output holds.
    pub const Sizes = struct { bytes: u32, lines: u32, tags: u32, marks: u32 };

    /// A step's: its printed lines.
    pub const step_sizes: Sizes = .{
        .bytes = step_bytes_max,
        .lines = step_lines_max,
        .tags = step_tags_max,
        .marks = step_marks_max,
    };

    /// A menu's: its titles, a line each, as long as a text value at most.
    pub const menu_sizes: Sizes = .{
        .bytes = limits.options_offered_per_step_max * limits.text_value_bytes_max,
        .lines = limits.options_offered_per_step_max,
        .tags = limits.options_offered_per_step_max * limits.tags_per_line_max,
        .marks = limits.options_offered_per_step_max * line_marks_max,
    };

    pub fn carve(carver: *Carver) Output {
        return carve_sized(carver, step_sizes);
    }

    pub fn carve_sized(carver: *Carver, sizes: Sizes) Output {
        assert(sizes.lines > 0 and sizes.bytes > 0);
        return .{
            .bytes = carver.take(u8, sizes.bytes),
            .lines = carver.take(Line, sizes.lines),
            .tags = carver.take(Range, sizes.tags),
            .spans = carver.take(Span, sizes.marks),
            .pauses = carver.take(Pause, sizes.marks),
        };
    }

    /// Empty, for a new step. A line glued to the last step's still continues it (§9.3.2),
    /// but another speaker's starts anew (§9.3.3).
    pub fn clear(output: *Output) void {
        output.bytes_count = 0;
        output.lines_count = 0;
        output.tags_count = 0;
        output.spans_count = 0;
        output.pauses_count = 0;
        output.pending_tags = 0;
    }

    pub fn text_of(output: *const Output, range: Range) []const u8 {
        assert(range.start + range.count <= output.bytes_count);
        return output.bytes[range.start..][0..range.count];
    }

    /// A `tag` row: its tag goes with the next line (§5.1.2).
    pub fn tag(output: *Output, environment: *Environment, message: u32) Error!void {
        try output.add_tag(environment, message);
    }

    /// A `say` row's line, or nothing if it prints empty: then its tags go too (§9.1.3).
    pub fn say(output: *Output, environment: *Environment, message: u32) Error!void {
        const linked = environment.story.linked;
        const record = linked.tables.messages[message];
        var composed: Composed = .{};
        try compose(environment, message, &composed);
        const speaker = speaker_of(linked, record.speaker);
        if (output.lines_count > 0) {
            const last = output.lines[output.lines_count - 1];
            if (last.glue and last.speaker != speaker) return error.GlueBetweenSpeakers;
        }
        if (composed.text_count == 0 and !composed.glue) {
            output.tags_count = output.pending_tags;
            return;
        }
        if (output.lines_count == output.lines.len) return error.OutputFull;
        const tags_start = try output.lead_tags(environment);
        for (record.tags.start..record.tags.start + record.tags.count) |tag_message| {
            try output.add_tag(environment, @intCast(tag_message));
        }
        const speaker_name = try output.add_name(environment, speaker);
        const text = try output.add_bytes(composed.text[0..composed.text_count]);
        const spans_start = output.spans_count;
        const pauses_start = output.pauses_count;
        try output.add_marks(
            composed.spans[0..composed.spans_count],
            composed.pauses[0..composed.pauses_count],
        );
        output.lines[output.lines_count] = .{
            .message = message,
            .line_id = linked.line_id(message),
            .text = text,
            .speaker = speaker,
            .speaker_name = speaker_name,
            .tone = linked.strings.get(record.tone),
            .tags = .{ .start = tags_start, .count = output.tags_count - tags_start },
            .spans = .{ .start = spans_start, .count = output.spans_count - spans_start },
            .pauses = .{ .start = pauses_start, .count = output.pauses_count - pauses_start },
            .glue = composed.glue,
            .sender = output.sender,
        };
        output.lines_count += 1;
        output.pending_tags = output.tags_count;
    }

    /// Where the next line's tags start: the tag rows' since the last line, after the
    /// story's if they are due (§9.4.2).
    fn lead_tags(output: *Output, environment: *Environment) Error!u32 {
        const tags_start = output.pending_tags;
        if (environment.story.story_tags_due) {
            const story_tags_start = output.tags_count;
            try output.add_story_tags(environment);
            // The story's tags come first, before the tag rows' (§9.4.2).
            const tags = output.tags[tags_start..output.tags_count];
            std.mem.rotate(Range, tags, story_tags_start - tags_start);
        }
        assert(tags_start <= output.tags_count);
        return tags_start;
    }

    /// An option's title (§4.8): a line of narration with its own tags, kept even if it
    /// prints empty, at the place this returns among the lines.
    pub fn title(output: *Output, environment: *Environment, message: u32) Error!u32 {
        const record = environment.story.linked.tables.messages[message];
        assert(record.speaker.is_none());
        var composed: Composed = .{};
        try compose(environment, message, &composed);
        if (output.lines_count == output.lines.len) return error.OutputFull;
        const tags_start = output.tags_count;
        for (record.tags.start..record.tags.start + record.tags.count) |tag_message| {
            try output.add_tag(environment, @intCast(tag_message));
        }
        const text = try output.add_bytes(composed.text[0..composed.text_count]);
        const spans_start = output.spans_count;
        const pauses_start = output.pauses_count;
        try output.add_marks(
            composed.spans[0..composed.spans_count],
            composed.pauses[0..composed.pauses_count],
        );
        output.lines[output.lines_count] = .{
            .message = message,
            .line_id = environment.story.linked.line_id(message),
            .text = text,
            .speaker = none,
            .speaker_name = .empty,
            .tone = "",
            .tags = .{ .start = tags_start, .count = output.tags_count - tags_start },
            .spans = .{ .start = spans_start, .count = output.spans_count - spans_start },
            .pauses = .{ .start = pauses_start, .count = output.pauses_count - pauses_start },
            .glue = composed.glue,
            .sender = output.sender,
        };
        output.lines_count += 1;
        output.pending_tags = output.tags_count;
        return output.lines_count - 1;
    }

    /// `from`'s line `place` printed again, as a `say` option prints its title when it is
    /// picked (§8.5.6.3), with the tags due before it.
    pub fn copy_line(
        output: *Output,
        environment: *Environment,
        from: *const Output,
        place: u32,
    ) Error!void {
        assert(place < from.lines_count);
        const line = from.lines[place];
        if (output.lines_count > 0) {
            const last = output.lines[output.lines_count - 1];
            if (last.glue and last.speaker != line.speaker) return error.GlueBetweenSpeakers;
        }
        if (output.lines_count == output.lines.len) return error.OutputFull;
        const tags_start = try output.lead_tags(environment);
        for (from.tags[line.tags.start..][0..line.tags.count]) |tag_text| {
            if (output.tags_count == output.tags.len) return error.OutputFull;
            output.tags[output.tags_count] = try output.add_bytes(from.text_of(tag_text));
            output.tags_count += 1;
        }
        const text = try output.add_bytes(from.text_of(line.text));
        const spans_start = output.spans_count;
        const pauses_start = output.pauses_count;
        try output.add_marks(
            from.spans[line.spans.start..][0..line.spans.count],
            from.pauses[line.pauses.start..][0..line.pauses.count],
        );
        var copied = line;
        copied.text = text;
        copied.sender = output.sender;
        copied.speaker_name = .empty;
        copied.tags = .{ .start = tags_start, .count = output.tags_count - tags_start };
        copied.spans = .{ .start = spans_start, .count = output.spans_count - spans_start };
        copied.pauses = .{ .start = pauses_start, .count = output.pauses_count - pauses_start };
        output.lines[output.lines_count] = copied;
        output.lines_count += 1;
        output.pending_tags = output.tags_count;
    }

    fn add_name(output: *Output, environment: *Environment, speaker: u32) Error!Range {
        if (speaker == none) return .empty;
        const name = environment.story.linked.tables.characters[speaker].name;
        if (name == compiler.unit.unit_tables.no_record) return .empty;
        var composed: Composed = .{};
        try compose(environment, name, &composed);
        return output.add_bytes(composed.text[0..composed.text_count]);
    }

    fn add_story_tags(output: *Output, environment: *Environment) Error!void {
        environment.story.story_tags_due = false;
        for (environment.story.linked.tables.story_tags) |story_tag| {
            try output.add_tag(environment, story_tag.message);
        }
    }

    fn add_tag(output: *Output, environment: *Environment, message: u32) Error!void {
        var composed: Composed = .{};
        try compose_tag(environment, message, &composed);
        if (output.tags_count == output.tags.len) return error.OutputFull;
        const text = try output.add_bytes(composed.text[0..composed.text_count]);
        output.tags[output.tags_count] = text;
        output.tags_count += 1;
    }

    fn add_bytes(output: *Output, bytes: []const u8) Error!Range {
        if (bytes.len > output.bytes.len - output.bytes_count) return error.OutputFull;
        const start = output.bytes_count;
        @memcpy(output.bytes[start..][0..bytes.len], bytes);
        output.bytes_count += @intCast(bytes.len);
        return .{ .start = start, .count = @intCast(bytes.len) };
    }

    fn add_marks(output: *Output, spans: []const Span, pauses: []const Pause) Error!void {
        if (spans.len > output.spans.len - output.spans_count) return error.OutputFull;
        if (pauses.len > output.pauses.len - output.pauses_count) return error.OutputFull;
        @memcpy(output.spans[output.spans_count..][0..spans.len], spans);
        @memcpy(output.pauses[output.pauses_count..][0..pauses.len], pauses);
        output.spans_count += @intCast(spans.len);
        output.pauses_count += @intCast(pauses.len);
    }
};

/// Whether message `message` has inline logic: a piece that isn't text.
fn has_logic(linked: *const Linked, message: u32) bool {
    const range = linked.tables.messages[message].pieces;
    for (linked.tables.message_pieces[range.start..][0..range.count]) |piece| {
        if (piece.kind_of() != .text) return true;
    }
    return false;
}

/// The character a spoken line's speaker reference names, or `none`.
fn speaker_of(linked: *const Linked, reference: compiler.unit.ReferenceIndex) u32 {
    if (reference.is_none()) return none;
    const target = linked.targets[reference.to_int()];
    assert(target.kind == .character);
    return target.index;
}

/// One line, put together: its text, and its spans and pauses at their places in it.
pub const Composed = struct {
    text: [limits.text_value_bytes_max]u8 = undefined,
    text_count: u32 = 0,
    spans: [line_marks_max]Span = undefined,
    spans_count: u32 = 0,
    pauses: [line_marks_max]Pause = undefined,
    pauses_count: u32 = 0,
    glue: bool = false,
};

/// An open value or form: which choice prints, which one the pieces are in, where its text
/// starts, whether it prints at all, and the span it opened.
const Form = struct {
    chosen: u32,
    choice: u32 = 0,
    start: u32,
    printing: bool,
    marker: bool = false,
    span: u32 = none,

    /// A form inside a choice that doesn't print: nothing in it prints either.
    fn silent(start: u32) Form {
        return .{ .chosen = 0, .start = start, .printing = false };
    }

    fn printed(start: u32, chosen: u32) Form {
        return .{ .chosen = chosen, .start = start, .printing = true };
    }
};

/// The choices of the variations that a line reached: its translation prints the same.
const Choices = struct {
    sites: [sites_max]u32 = undefined,
    chosen: [sites_max]u32 = undefined,
    count: u32 = 0,

    /// The shortest variation, `{@once:a}`, takes more bytes of its line.
    const sites_max = limits.line_token_bytes_max / 8;

    fn add(choices: *Choices, site: u32, chosen: u32) Error!void {
        // Only a damaged story has a longer line.
        if (choices.count == sites_max) return error.OutputFull;
        choices.sites[choices.count] = site;
        choices.chosen[choices.count] = chosen;
        choices.count += 1;
    }

    fn find(choices: *const Choices, site: u32) ?u32 {
        const sites = choices.sites[0..choices.count];
        const place = std.mem.indexOfScalar(u32, sites, site) orelse return null;
        return choices.chosen[place];
    }
};

/// The line of message `message`, worked out in `environment`, into `composed`, in the
/// language of the story's pack if that has a translation of it.
pub fn compose(environment: *Environment, message: u32, composed: *Composed) Error!void {
    return compose_checked(environment, message, composed, null);
}

/// The line's text in the source language is always worked out: what that changes, a roll or
/// a variation, is all that changes, and an error it meets is the line's in every language
/// (§10.5). Its translation then changes nothing, and one that meets an error, breaks the tag
/// schema `schema`, or is too long isn't printed: the source's text is.
fn compose_checked(
    environment: *Environment,
    message: u32,
    composed: *Composed,
    schema: ?*const TagSchema,
) Error!void {
    assert(environment.printing == null);
    const story = environment.story;
    const pack = if (environment.raw) null else story.starting.pack;
    const language = if (pack) |own| own.language_of(message) else null;
    var stream = environment.stream.*;
    var choices: Choices = .{};
    try compose_text(environment, message, null, &choices, composed);
    if (schema) |own| if (has_logic(story.linked, message)) try check_tag(own, composed);
    if (language == null) return;
    const starting = story.starting.printing();
    var printing = environment.*;
    printing.printing = &starting;
    printing.stream = &stream;
    printing.trial = true;
    var translated: Composed = .{};
    compose_text(&printing, message, language, &choices, &translated) catch return;
    if (schema) |own| check_tag(own, &translated) catch return;
    composed.* = translated;
}

/// The text of message `message` in `language`, null for the source's: that adds the choices
/// of its variations to `choices`, and a translation takes them from there.
fn compose_text(
    environment: *Environment,
    message: u32,
    language: ?Language,
    choices: *Choices,
    composed: *Composed,
) Error!void {
    assert((language == null) == (environment.printing == null));
    const linked = environment.starting().lines_of(language);
    const record = linked.tables.messages[message];
    var composer: Composer = .{
        .environment = environment,
        .linked = linked,
        .language = language,
        .choices = choices,
        .composed = composed,
    };
    for (linked.tables.message_pieces[record.pieces.start..][0..record.pieces.count]) |piece| {
        try composer.add(piece);
    }
    assert(composer.forms_count == 0);
    normalize(composed);
}

/// The tag of message `message`, checked against the tag schema if it has inline logic
/// (§9.4.5): the link checked the others. Its values print raw, but in a translated tag.
fn compose_tag(environment: *Environment, message: u32, composed: *Composed) Error!void {
    const linked = environment.story.linked;
    assert(!environment.raw);
    environment.raw = !is_translated_tag(linked, message);
    defer environment.raw = false;
    const schema = if (linked.documents.tag_schema) |*found| found else null;
    try compose_checked(environment, message, composed, schema);
}

fn check_tag(schema: *const TagSchema, composed: *const Composed) Error!void {
    const tag_text = composed.text[0..composed.text_count];
    if (compiler.story_tags.failure_of(schema, tag_text) != null) return error.TagInvalid;
}

/// Whether the tag of message `message` is one whose text is translated (§10.1.4).
fn is_translated_tag(linked: *const Linked, message: u32) bool {
    const schema = if (linked.documents.tag_schema) |*found| found else return false;
    const range = linked.tables.messages[message].pieces;
    if (range.count == 0) return false;
    const first = linked.tables.message_pieces[range.start];
    if (first.kind_of() != .text) return false;
    return compiler.story_tags.is_translated(schema, linked.strings.get(first.text));
}

/// Writes the story's tag `place` as it reads now (§9.4.2). It changes nothing: a roll or
/// a variation in it counts on a copy, as in a trial run.
pub fn write_story_tag(
    story: *Story,
    place: u32,
    writer: *std.Io.Writer,
) (Error || std.Io.Writer.Error)!void {
    const story_tags = story.linked.tables.story_tags;
    assert(place < story_tags.len);
    const area = story.state.area;
    var stream: u64 = if (area == none) 0 else story.state.streams[area];
    var environment: Environment = .{
        .story = story,
        .stream = &stream,
        .heap_base = story.run.heap.top,
        .trial = true,
    };
    var composed: Composed = .{};
    try compose_tag(&environment, story_tags[place].message, &composed);
    try writer.writeAll(composed.text[0..composed.text_count]);
}

const Composer = struct {
    environment: *Environment,
    /// The story whose messages are the lines in `language`, null for the source's.
    linked: *const Linked,
    language: ?Language,
    choices: *Choices,
    composed: *Composed,
    forms: [limits.inline_nesting_max + 1]Form = undefined,
    forms_count: u32 = 0,
    /// A form printed nothing and had no space before it: the next space goes.
    drop_space: bool = false,

    fn printing(composer: *const Composer) bool {
        for (composer.forms[0..composer.forms_count]) |form| {
            if (!form.printing or form.chosen != form.choice) return false;
        }
        return true;
    }

    fn add(composer: *Composer, piece: MessagePiece) Error!void {
        const linked = composer.linked;
        const printing_now = composer.printing();
        switch (piece.kind_of()) {
            .text => if (printing_now) try composer.write(linked.strings.get(piece.text)),
            .value => try composer.open_value(piece, printing_now),
            .form_if, .form_builtin => try composer.open_form(piece, printing_now),
            .separator => composer.forms[composer.forms_count - 1].choice += 1,
            .close => composer.close(),
            .glue => composer.composed.glue = true,
            .broken => {},
        }
    }

    fn write(composer: *Composer, bytes_given: []const u8) Error!void {
        var bytes = bytes_given;
        if (composer.drop_space and bytes.len > 0) {
            composer.drop_space = false;
            if (bytes[0] == ' ') bytes = bytes[1..];
        }
        const composed = composer.composed;
        if (bytes.len > composed.text.len - composed.text_count) return error.TextTooLong;
        @memcpy(composed.text[composed.text_count..][0..bytes.len], bytes);
        composed.text_count += @intCast(bytes.len);
    }

    fn push(composer: *Composer, form: Form) void {
        assert(composer.forms_count < composer.forms.len);
        composer.forms[composer.forms_count] = form;
        composer.forms_count += 1;
    }

    /// `{expr}`: its value printed, or a marker's place.
    fn open_value(composer: *Composer, piece: MessagePiece, printing_now: bool) Error!void {
        const start = composer.composed.text_count;
        if (!printing_now) return composer.push(.silent(start));
        const linked = composer.linked;
        const code = piece.code;
        assert(code.count >= 1);
        const last = code.start + code.count - 1;
        const opcode: Opcode = @fromBackingInt(@intCast(linked.tables.code_opcodes[last]));
        if (opcode == .builtin and is_pause(linked.tables.code_operands[last])) {
            const arguments: evaluate.Range = .{ .start = code.start, .count = code.count - 1 };
            const seconds = try composer.run_slot(arguments);
            try composer.add_pause(seconds);
            var marker: Form = .printed(start, 0);
            marker.marker = true;
            return composer.push(marker);
        }
        var buffer: [limits.text_value_bytes_max]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);
        try composer.run_and_print(code, &writer);
        try composer.write(writer.buffered());
        composer.push(.{ .chosen = 0, .start = start, .printing = true });
    }

    fn add_pause(composer: *Composer, seconds: Value) Error!void {
        const composed = composer.composed;
        const amount: f32 = switch (seconds) {
            .whole => |whole| @floatFromInt(whole),
            .decimal => |decimal| decimal,
            else => return error.TypeMismatch,
        };
        if (composed.pauses_count == composed.pauses.len) return error.OutputFull;
        composed.pauses[composed.pauses_count] = .{ .at = composed.text_count, .seconds = amount };
        composed.pauses_count += 1;
    }

    /// `{if c: …`, `{@plural(n): …`, `{@em: …`, `{@style(.x): …`: which choice prints.
    fn open_form(composer: *Composer, piece: MessagePiece, printing_now: bool) Error!void {
        const start = composer.composed.text_count;
        if (!printing_now) return composer.push(.silent(start));
        const environment = composer.environment;
        if (piece.kind_of() == .form_if) {
            const condition = try composer.run_slot(range_of(piece.code));
            const truth = try operators.truth_of(condition);
            return composer.push(.printed(start, if (truth) 0 else 1));
        }
        const call: core.code.BuiltinCall = @bitCast(piece.builtin);
        const name = core.builtins.builtins[call.builtin].name;
        if (std.mem.eql(u8, name, "@plural")) {
            const number = try composer.run_slot(range_of(piece.code));
            const chosen = try environment.plural_choice(number, composer.language);
            return composer.push(.{ .chosen = chosen, .start = start, .printing = true });
        }
        if (std.mem.eql(u8, name, "@em") or std.mem.eql(u8, name, "@style")) {
            const style = if (call.arguments == 0) "" else try composer.style_name(piece);
            const span = try composer.open_span(style);
            return composer.push(.{ .chosen = 0, .start = start, .printing = true, .span = span });
        }
        const chosen = try composer.choose(piece);
        composer.push(.{ .chosen = chosen, .start = start, .printing = true });
    }

    /// The choice of a variation (§6.2): its site counts only when it is reached. Used up,
    /// `@once` chooses past its choices, so nothing prints. A translation prints the choice
    /// that the line's own text took.
    fn choose(composer: *Composer, piece: MessagePiece) Error!u32 {
        assert(piece.site != none);
        const environment = composer.environment;
        if (composer.language != null) {
            if (composer.choices.find(piece.site)) |chosen| return chosen;
        }
        const stream = environment.stream;
        const record = environment.story.linked.tables.variation_sites[piece.site];
        // A trial run's variation counts on a copy (§8.7.3).
        const sites = environment.story.state.sites;
        var site_copy = sites[piece.site];
        const site = if (environment.trial) &site_copy else &sites[piece.site];
        const chosen = variations.choose(record, site, stream);
        if (composer.language == null) try composer.choices.add(piece.site, chosen);
        return chosen;
    }

    fn style_name(composer: *Composer, piece: MessagePiece) Error![]const u8 {
        var heap_now = composer.fresh_heap();
        const environment = composer.environment;
        var evaluator_now = composer.evaluator(&heap_now);
        const item = try evaluator_now.run(range_of(piece.code));
        if (item != .set) return error.TypeMismatch;
        const context: operators.Context = .{ .heap = &heap_now, .enums = environment.enums() };
        if (operators.count(context, item.set) != 1) return error.NotOneItem;
        const member = operators.lowest_highest(context, item.set).?.lowest;
        const enums = environment.enums();
        return enums.item_names[enums.item_starts[member.enum_index] + member.place];
    }

    fn open_span(composer: *Composer, style: []const u8) Error!u32 {
        const composed = composer.composed;
        if (composed.spans_count == composed.spans.len) return error.OutputFull;
        const at = composed.text_count;
        composed.spans[composed.spans_count] = .{ .start = at, .end = at, .style = style };
        composed.spans_count += 1;
        return composed.spans_count - 1;
    }

    /// `}`: a span ends; a form that printed nothing takes a space next to it (§9.2).
    fn close(composer: *Composer) void {
        assert(composer.forms_count > 0);
        composer.forms_count -= 1;
        const form = composer.forms[composer.forms_count];
        const composed = composer.composed;
        if (form.span != none) composed.spans[form.span].end = composed.text_count;
        if (!form.printing or form.marker or composed.text_count != form.start) return;
        if (form.start > 0 and composed.text[form.start - 1] == ' ') {
            composed.text_count -= 1;
            shift_marks(composed, form.start, -1);
        } else {
            composer.drop_space = true;
        }
    }

    /// The heap above the words the run keeps (`Environment.heap_base`).
    fn fresh_heap(composer: *const Composer) Heap {
        const environment = composer.environment;
        const words = environment.story.starting.buffers.heap;
        assert(environment.heap_base <= words.len);
        return .{ .words = words, .top = environment.heap_base };
    }

    fn evaluator(composer: *Composer, heap_given: *Heap) evaluate.Evaluator(Environment) {
        const buffers = composer.environment.story.starting.buffers;
        var result: evaluate.Evaluator(Environment) = .init(
            composer.environment,
            heap_given,
            buffers.stack,
            buffers.ends,
            evaluation_steps_max,
        );
        result.parameters = composer.environment.parameters;
        return result;
    }

    /// A slot's value, which holds no heap words: a number, a truth or a set's count.
    fn run_slot(composer: *Composer, code: evaluate.Range) Error!Value {
        var heap_now = composer.fresh_heap();
        var evaluator_now = composer.evaluator(&heap_now);
        const value = try evaluator_now.run(code);
        return switch (value) {
            .text, .set => error.TypeMismatch,
            else => value,
        };
    }

    fn run_and_print(composer: *Composer, code: CodeRange, writer: *std.Io.Writer) Error!void {
        var heap_now = composer.fresh_heap();
        var evaluator_now = composer.evaluator(&heap_now);
        evaluator_now.is_printing = composer.language != null;
        const value = try evaluator_now.run(range_of(code));
        const environment = composer.environment;
        const context: operators.Context = .{
            .heap = &heap_now,
            .enums = environment.enums(),
            .format = environment.format(composer.language),
        };
        try operators.write_value(context, writer, value);
    }
};

/// The evaluation steps a slot may take: as a starting value's (§13.1).
const evaluation_steps_max = limits.evaluation_steps_per_starting_value_max;

fn range_of(code: anytype) evaluate.Range {
    return .{ .start = code.start, .count = code.count };
}

fn is_pause(operand: u32) bool {
    const call: core.code.BuiltinCall = @bitCast(operand);
    return std.mem.eql(u8, core.builtins.builtins[call.builtin].name, "@pause");
}

/// The spans' and pauses' places at or past `from`, moved by `by`.
fn shift_marks(composed: *Composed, from: u32, by: i32) void {
    for (composed.spans[0..composed.spans_count]) |*span| {
        if (span.start >= from) span.start = @intCast(@as(i64, span.start) + by);
        if (span.end >= from) span.end = @intCast(@as(i64, span.end) + by);
    }
    for (composed.pauses[0..composed.pauses_count]) |*pause| {
        if (pause.at >= from) pause.at = @intCast(@as(i64, pause.at) + by);
    }
}

/// Trims the line, but a glued line's end (§9.3.1), and makes each run of spaces one
/// (§9.1.2), moving the marks with the text.
fn normalize(composed: *Composed) void {
    var places: [limits.text_value_bytes_max + 1]u32 = undefined;
    const text = composed.text[0..composed.text_count];
    var kept: u32 = 0;
    for (text, 0..) |byte, index| {
        places[index] = kept;
        const leading = kept == 0 and byte == ' ';
        const repeated = byte == ' ' and kept > 0 and composed.text[kept - 1] == ' ';
        if (leading or repeated) continue;
        composed.text[kept] = byte;
        kept += 1;
    }
    places[text.len] = kept;
    if (!composed.glue) {
        while (kept > 0 and composed.text[kept - 1] == ' ') kept -= 1;
    }
    for (composed.spans[0..composed.spans_count]) |*span| {
        span.start = @min(places[span.start], kept);
        span.end = @min(places[span.end], kept);
    }
    for (composed.pauses[0..composed.pauses_count]) |*pause| {
        pause.at = @min(places[pause.at], kept);
    }
    composed.text_count = kept;
}
