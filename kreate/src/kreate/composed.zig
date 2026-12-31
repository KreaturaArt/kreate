//! A line put together piece by piece (spec §9.1, §9.2): its text, and its spans and pauses at
//! their places in it. A printed line (output.zig) and a line of a text template (texts.zig)
//! are put together alike: which choice of a form prints, the space that goes with a form that
//! prints nothing, and the trimming at the end.

const std = @import("std");
const assert = std.debug.assert;
const limits = @import("core").limits;
const Take = @import("takes.zig").Take;

pub const none = std.math.maxInt(u32);

/// A line's spans and pauses, at most.
pub const line_marks_max = 32;

pub const Error = error{
    /// A text over `limits.text_value_bytes_max` bytes (§13.1).
    TextTooLong,
    /// More spans or pauses than a line holds (§13.3.4).
    OutputFull,
};

/// `{@em: …}` or `{@style(.x): …}`: where it starts and ends in its line's text, and its
/// style's item name, empty for `@em` (§9.1.4).
pub const Span = struct { start: u32, end: u32, style: []const u8 };

/// `{@pause(seconds)}`: where it stands in its line's text (§7).
pub const Pause = struct { at: u32, seconds: f32 };

/// One line, put together: its text, and its spans and pauses at their places in it.
pub const Composed = struct {
    text: [limits.text_value_bytes_max]u8 = undefined,
    text_count: u32 = 0,
    spans: [line_marks_max]Span = undefined,
    spans_count: u32 = 0,
    pauses: [line_marks_max]Pause = undefined,
    pauses_count: u32 = 0,
    glue: bool = false,
    /// The voice take that a printed line's words are of.
    take: Take = .{},
    /// The language that a printed line's words are in, among its pack's, or `none` for the
    /// source's.
    language: u32 = none,

    pub fn add_pause(composed: *Composed, seconds: f32) Error!void {
        if (composed.pauses_count == composed.pauses.len) return error.OutputFull;
        composed.pauses[composed.pauses_count] = .{ .at = composed.text_count, .seconds = seconds };
        composed.pauses_count += 1;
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
    pub fn normalize(composed: *Composed) void {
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
};

/// The forms that are open while a line's pieces are added to `composed`.
pub const Layout = struct {
    composed: *Composed,
    forms: [limits.inline_nesting_max + 1]Form = undefined,
    forms_count: u32 = 0,
    /// A form printed nothing and had no space before it: the next space goes.
    drop_space: bool = false,

    /// Whether a piece that comes now prints.
    pub fn printing(layout: *const Layout) bool {
        for (layout.forms[0..layout.forms_count]) |form| {
            if (!form.printing or form.chosen != form.choice) return false;
        }
        return true;
    }

    pub fn write(layout: *Layout, bytes_given: []const u8) Error!void {
        var bytes = bytes_given;
        if (layout.drop_space and bytes.len > 0) {
            layout.drop_space = false;
            if (bytes[0] == ' ') bytes = bytes[1..];
        }
        const composed = layout.composed;
        if (bytes.len > composed.text.len - composed.text_count) return error.TextTooLong;
        @memcpy(composed.text[composed.text_count..][0..bytes.len], bytes);
        composed.text_count += @intCast(bytes.len);
    }

    fn open(layout: *Layout, form: Form) void {
        assert(layout.forms_count < layout.forms.len);
        layout.forms[layout.forms_count] = form;
        layout.forms_count += 1;
    }

    /// A value or a form inside a choice that doesn't print: nothing in it prints either.
    pub fn begin_silent(layout: *Layout) void {
        layout.open(.{ .chosen = 0, .start = layout.composed.text_count, .printing = false });
    }

    /// `{expr}`, which printed its value from `start` on.
    pub fn begin_value(layout: *Layout, start: u32) void {
        assert(start <= layout.composed.text_count);
        layout.open(.{ .chosen = 0, .start = start, .printing = true });
    }

    /// `{@pause(1)}`: it prints nothing, but takes no space next to it.
    pub fn begin_marker(layout: *Layout) void {
        const start = layout.composed.text_count;
        layout.open(.{ .chosen = 0, .start = start, .printing = true, .marker = true });
    }

    /// A form whose choice `chosen` prints: none, past its choices.
    pub fn begin_choices(layout: *Layout, chosen: u32) void {
        const start = layout.composed.text_count;
        layout.open(.{ .chosen = chosen, .start = start, .printing = true });
    }

    /// `{@em: …}`, or `{@style(.x): …}` with the item's name.
    pub fn begin_span(layout: *Layout, style: []const u8) Error!void {
        const composed = layout.composed;
        if (composed.spans_count == composed.spans.len) return error.OutputFull;
        const at = composed.text_count;
        composed.spans[composed.spans_count] = .{ .start = at, .end = at, .style = style };
        const span = composed.spans_count;
        composed.spans_count += 1;
        layout.open(.{ .chosen = 0, .start = at, .printing = true, .span = span });
    }

    /// `/`: the next choice of the innermost form.
    pub fn next_choice(layout: *Layout) void {
        assert(layout.forms_count > 0);
        layout.forms[layout.forms_count - 1].choice += 1;
    }

    /// `}`: a span ends; a form that printed nothing takes a space next to it (§9.2).
    pub fn close(layout: *Layout) void {
        assert(layout.forms_count > 0);
        layout.forms_count -= 1;
        const form = layout.forms[layout.forms_count];
        const composed = layout.composed;
        if (form.span != none) composed.spans[form.span].end = composed.text_count;
        if (!form.printing or form.marker or composed.text_count != form.start) return;
        if (form.start > 0 and composed.text[form.start - 1] == ' ') {
            composed.text_count -= 1;
            composed.shift_marks(form.start, -1);
        } else {
            layout.drop_space = true;
        }
    }
};
