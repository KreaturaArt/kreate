//! Expressions that a tool asks of a story that plays (spec §11.4.6), each checked as a
//! condition would be and worked out in the story as it stands. They are linked beside the
//! story's units, a function each, as a story of their own whose records the playing one
//! shares (the compiler's story_beside.zig), so a link is kept for as long as the story, the
//! place and the expressions are the same, and its values are read after every step.
//!
//! It changes nothing: a roll of a stream is refused, no observer hears of it, and an extern
//! function is asked as by any condition.
//!
//! It allocates, unlike most of this module, and needs the story's units, which only a tool has
//! that linked the story itself: a release build has neither them nor a compiler.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const compiler = @import("compiler");
const runtime = @import("runtime");
const environment_module = @import("environment.zig");
const krtest_write = @import("krtest_write.zig");
const story_module = @import("story.zig");

const story_beside = compiler.story_beside;
const Allocator = std.mem.Allocator;
const Heap = runtime.values.Heap;
const Imported = compiler.story_import.Imported;
const Linked = compiler.story_linked.Linked;
const Node = runtime.values.Node;
const StartingEnv = compiler.story_starting.Env;
const Story = story_module.Story;
const Value = runtime.values.Value;
const Writer = std.Io.Writer;
const alignment = std.mem.Alignment.fromByteUnits(story_module.alignment_max);
const evaluation_steps_max = core.limits.evaluation_steps_per_starting_value_max;

pub const none = compiler.story_tree.none;
pub const Error = runtime.evaluate.Error;

/// The most bytes of an expression, and the most that are linked at once.
pub const bytes_max = 1024;
pub const count_max = 256;
/// A data value that isn't a number, a text or an item is shown as its file has it, cut here.
const data_bytes_max = 200;

/// Why an expression can't be worked out in the story.
pub const Refusal = struct {
    /// The code point of the expression that it is about, from 1.
    column: u32,
    message: []const u8,
};

pub const Expressions = struct {
    /// Holds the link; emptied before the next.
    arena: std.heap.ArenaAllocator,
    asked: []Asked = &.{},
    linked: ?*const Linked = null,
    /// The playing story, as the linked expressions read it: made again before each reading.
    stand_in: *Story = undefined,
    starting: StartingEnv = undefined,
    functions_bound: []bool = &.{},

    const Asked = struct {
        text: []const u8,
        refusal: ?Refusal = null,
        /// Its function's record, once linked.
        function: u32 = none,
    };

    pub fn init(allocator: Allocator) Expressions {
        return .{ .arena = .init(allocator) };
    }

    pub fn deinit(expressions: *Expressions) void {
        expressions.arena.deinit();
        expressions.* = undefined;
    }

    /// Links `texts` beside `imported`, whose link `story` plays. Their names are those seen
    /// from `area`, a record of the story, or from its root for `none`. One that doesn't check
    /// has its `refusal`, and keeps none of the others from linking.
    pub fn link(
        expressions: *Expressions,
        story: *const Story,
        imported: *const Imported,
        area: u32,
        texts: []const []const u8,
    ) Allocator.Error!void {
        assert(texts.len <= count_max);
        expressions.linked = null;
        expressions.asked = &.{};
        _ = expressions.arena.reset(.retain_capacity);
        const arena = expressions.arena.allocator();
        const asked = try arena.alloc(Asked, texts.len);
        for (asked, texts) |*one, text| {
            one.* = .{ .text = try arena.dupe(u8, text), .refusal = unreadable(text) };
        }
        expressions.asked = asked;
        try expressions.read_each();
        const tables = &story.linked.tables;
        const scope = if (area == none) none else tables.areas[area].declaration.to_int();
        const place = story_beside.place_of(&story.linked.tree, scope);
        // Each try that fails refuses one more at least.
        for (0..texts.len + 1) |_| {
            if (expressions.pending() == 0) return;
            const linked = try expressions.try_link(imported, place) orelse continue;
            return expressions.keep(story, linked);
        }
        unreachable;
    }

    /// Refuses each expression that doesn't read. Each is read on its own, as an error of one
    /// may take the next one's line with it.
    fn read_each(expressions: *Expressions) Allocator.Error!void {
        const arena = expressions.arena.allocator();
        const bytes = story_beside.read_memory_bytes(line_bytes_max);
        const memory = try arena.alignedAlloc(u8, alignment, @intCast(bytes));
        for (expressions.asked, 0..) |*one, index| {
            if (one.refusal != null) continue;
            var buffer: [line_bytes_max]u8 = undefined;
            var line: Writer = .fixed(&buffer);
            // A name and an expression fit.
            write_function(&line, index, one.text) catch unreachable;
            line.writeByte('\n') catch unreachable;
            const sink = story_beside.read_alone(line.buffered(), memory);
            if (sink.total() == 0) continue;
            one.refusal = try refusal_of(arena, one.text, @intCast(index), 1, &sink.list()[0]);
        }
    }

    /// How many aren't refused.
    fn pending(expressions: *const Expressions) u32 {
        var count: u32 = 0;
        for (expressions.asked) |*one| count += @intFromBool(one.refusal == null);
        return count;
    }

    /// The story linked with those not refused, or null, and some are refused for it.
    fn try_link(
        expressions: *Expressions,
        imported: *const Imported,
        place: compiler.story_import.Beside,
    ) Allocator.Error!?*const Linked {
        const arena = expressions.arena.allocator();
        const script = try expressions.script_of(arena);
        const import_bytes = story_beside.memory_bytes(imported, @intCast(script.len));
        const import_memory = try arena.alignedAlloc(u8, alignment, @intCast(import_bytes));
        var beside = story_beside.import(imported, script, place, import_memory);
        if (!beside.failed()) {
            const link_bytes = compiler.story_link.memory_bytes(&beside);
            const memory = try arena.alignedAlloc(u8, alignment, @intCast(link_bytes));
            if (compiler.story_link.link(&beside, memory).story) |story| {
                const linked = try arena.create(Linked);
                linked.* = story;
                return linked;
            }
        }
        try expressions.refuse(arena, &beside.sink);
        return null;
    }

    /// A function a line for each expression, in their order: an empty line for one refused.
    fn script_of(expressions: *const Expressions, arena: Allocator) Allocator.Error![]const u8 {
        var script: Writer.Allocating = .init(arena);
        for (expressions.asked, 0..) |*one, index| {
            if (one.refusal == null) write_function(&script.writer, index, one.text) catch
                return error.OutOfMemory;
            script.writer.writeByte('\n') catch return error.OutOfMemory;
        }
        return script.written();
    }

    /// Refuses each expression with a diagnostic, for its first; all for one of the story, which
    /// has no room for more.
    fn refuse(
        expressions: *Expressions,
        arena: Allocator,
        sink: *const compiler.story_diagnostics.Sink,
    ) Allocator.Error!void {
        const before = expressions.pending();
        for (sink.list()) |diagnostic| {
            const place = diagnostic.place orelse continue;
            if (!std.mem.eql(u8, diagnostic.path, story_beside.path)) continue;
            const index = place.line - 1;
            // The script's last line is empty.
            if (index >= expressions.asked.len) continue;
            const one = &expressions.asked[index];
            if (one.refusal != null) continue;
            one.refusal = try refusal_of(arena, one.text, index, place.line, &diagnostic);
        }
        if (expressions.pending() < before) return;
        const first = sink.list()[0];
        const message = try arena.dupe(u8, first.message);
        for (expressions.asked) |*one| {
            if (one.refusal == null) one.refusal = .{ .column = 1, .message = message };
        }
    }

    /// Keeps `linked`, which has a function for each expression that isn't refused.
    fn keep(
        expressions: *Expressions,
        story: *const Story,
        linked: *const Linked,
    ) Allocator.Error!void {
        const arena = expressions.arena.allocator();
        const own = &story.linked.tables;
        assert(linked.tables.variables.len == own.variables.len);
        assert(linked.tables.variation_sites.len == own.variation_sites.len);
        assert(linked.tables.areas.len == own.areas.len);
        const starting_bytes = compiler.story_starting.memory_bytes(&linked.tree);
        const memory = try arena.alignedAlloc(u8, alignment, @intCast(starting_bytes));
        expressions.starting = .init(linked, memory);
        expressions.functions_bound = try arena.alloc(bool, linked.tables.functions.len);
        @memset(expressions.functions_bound, false);
        @memcpy(expressions.functions_bound[0..own.functions.len], story.functions_bound);
        expressions.stand_in = try arena.create(Story);
        var function: u32 = @intCast(own.functions.len);
        for (expressions.asked) |*one| {
            if (one.refusal != null) continue;
            one.function = function;
            function += 1;
        }
        assert(function == linked.tables.functions.len);
        expressions.linked = linked;
    }

    /// Why the expression at `index` of those last linked has no value, if it didn't check.
    pub fn refusal(expressions: *const Expressions, index: u32) ?Refusal {
        return expressions.asked[index].refusal;
    }

    /// Room for the values of the expressions linked last, as much as a step has.
    pub fn fresh_heap(expressions: *Expressions) Heap {
        assert(expressions.linked != null);
        return .{ .words = expressions.starting.buffers.heap };
    }

    /// The value, in `story` as it stands, of the expression at `index`, which checked, its
    /// words at `heap`'s top. `story` plays the link the expressions were linked beside.
    pub fn value(
        expressions: *Expressions,
        story: *const Story,
        index: u32,
        heap: *Heap,
    ) Error!Value {
        const function = expressions.asked[index].function;
        assert(function != none and !story.run.stepping);
        const stand_in = expressions.stand_in;
        stand_in.* = story.*;
        stand_in.linked = expressions.linked.?;
        stand_in.observer = null;
        stand_in.functions_bound = expressions.functions_bound;
        stand_in.starting = expressions.starting;
        stand_in.starting.documents.reads = story.starting.documents.reads;
        stand_in.starting.replaced = story.starting.replaced;
        var no_stream: u64 = 0;
        var environment: environment_module.Environment = .{
            .story = stand_in,
            .stream = &no_stream,
            .choice_count = @intCast(story.offered().len),
            .is_asked = true,
        };
        var evaluator: runtime.evaluate.Evaluator(environment_module.Environment) = .init(
            &environment,
            heap,
            expressions.starting.buffers.stack,
            expressions.starting.buffers.ends,
            evaluation_steps_max,
        );
        const callable = expressions.starting.callable_of(function);
        assert(!callable.table and callable.parameters == 0);
        return evaluator.run(callable.value);
    }
};

/// What `diagnostic`, of the function of the expression `text` at `index`, which stands on
/// `line` of its script, says of it.
fn refusal_of(
    arena: Allocator,
    text: []const u8,
    index: u32,
    line: u32,
    diagnostic: *const compiler.story_diagnostics.Diagnostic,
) Allocator.Error!Refusal {
    // After a function, which a writer doesn't see here, comes the next declaration.
    const ends = std.mem.startsWith(u8, diagnostic.message, "expected a declaration");
    const message = if (ends)
        "the expression ends before this"
    else if (diagnostic.nearly) |edit|
        try std.fmt.allocPrint(arena, "{s}: did you mean '{s}'?", .{
            diagnostic.message, edit.text,
        })
    else
        try arena.dupe(u8, diagnostic.message);
    const place = diagnostic.place orelse return .{ .column = 1, .message = message };
    const head = head_bytes(index);
    // One of the whole function, or where the next line begins: then it ends too early.
    const length = std.unicode.utf8CountCodepoints(text) catch text.len;
    const end: u32 = @intCast(length + 1);
    const column = if (place.line != line) end else @min(@max(place.column, head + 1) - head, end);
    return .{ .column = column, .message = message };
}

/// Why `text` can't be an expression, whatever the story has, or null.
fn unreadable(text: []const u8) ?Refusal {
    if (std.mem.trim(u8, text, " \t").len == 0) return refused("an expression is missing");
    if (text.len > bytes_max) return refused(std.fmt.comptimePrint(
        "an expression is at most {d} bytes long",
        .{bytes_max},
    ));
    for (text) |byte| {
        if (std.ascii.isControl(byte) and byte != '\t') {
            return refused("an expression stands on one line");
        }
    }
    // A function's value may be one.
    if (std.mem.trimStart(u8, text, " \t")[0] == '|') {
        return refused("a text line is no expression: write a text in quotes");
    }
    return null;
}

fn refused(message: []const u8) Refusal {
    return .{ .column = 1, .message = message };
}

const name_prefix = "kreate_expression_";
const line_bytes_max = "function  = \n".len + name_prefix.len + 10 + bytes_max;

fn write_function(writer: *Writer, index: usize, text: []const u8) Writer.Error!void {
    try writer.print("function {s}{d} = {s}", .{ name_prefix, index, text });
}

/// The bytes before the expression in its function's line.
fn head_bytes(index: u32) u32 {
    var buffer: [64]u8 = undefined;
    var writer: Writer = .fixed(&buffer);
    write_function(&writer, index, "") catch unreachable;
    return @intCast(writer.end);
}

/// What a run-time error (§13.3) that stands in the place of a value says.
pub fn failure_text(failure: Error) []const u8 {
    return switch (failure) {
        error.TypeMismatch => "a value is of a type that can't stand there",
        error.DivisionByZero => "it divides by zero",
        error.ModulusNotPositive => "'@mod' takes a number above zero to divide by",
        error.NotOneItem => "'@value' takes one item, and the set has none or more",
        error.TextTooLong => "its text is too long",
        error.NotPrintable => "it prints a data value that is no number, text or item",
        error.HeapFull, error.StackFull => "its values take too much room",
        error.OutOfRange => "a number is past what its type holds",
        error.DataNull => "the data is null there",
        error.DataMissing => "the data has nothing there",
        error.TextTemplate => "a text template is the game's to fill in",
        error.NotVisited => "the area wasn't visited yet, so its variable has no value",
        error.EmptyRange => "the range ends before it begins",
        error.StepLimit => "it takes too many steps",
        error.DepthLimit => "its functions call each other too deep",
        error.DrawRefused => "'@random' and '@random_item' would move the story's random stream",
        // Only a preview stops, and the host declines within a call.
        error.PreviewStopped => unreachable,
    };
}

/// Writes any value: one a script can write as a literal (krtest_write.zig), and a data value
/// as its file has it, on one line.
pub fn write_value(
    story: *const Story,
    out: *Writer,
    value: Value,
    heap: *const Heap,
) Writer.Error!void {
    switch (value) {
        .data, .plural => |node| try write_data(story, out, node),
        .reference => unreachable,
        else => try krtest_write.write_value(story, out, value, heap),
    }
}

fn write_data(story: *const Story, out: *Writer, node: Node) Writer.Error!void {
    const document = &story.documents[node.data_file].?.document;
    const source = document.text(node.node);
    if (source.len == 0) return out.writeAll("empty");
    var written: u32 = 0;
    var words = std.mem.tokenizeAny(u8, source, " \t\r\n");
    while (words.next()) |word| {
        if (written > 0) try out.writeByte(' ');
        if (written + word.len > data_bytes_max) return out.writeAll("…");
        try out.writeAll(word);
        written += @intCast(word.len + 1);
    }
}
