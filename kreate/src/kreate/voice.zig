//! Every take of a story's lines in a language (spec §10.6): what `kreate voice` lists for the
//! actors. A line is put together as a step prints it (output.zig), but where that works out a
//! choice, each is taken in turn (tours.zig), and where a value hangs on an item, each item it
//! may be. So a take listed here has the name that the printed line gives.
//!
//! Which items a value may be is worked out from the story's code (item_flow.zig): it is at
//! least what a run can do, so a take may be listed that no run prints. Two choices of the same
//! condition, or of the same number, go together.
//!
//! Only the tools run it: it allocates from an arena its caller frees.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const runtime = @import("runtime");
const compiler = @import("compiler");
const composed_module = @import("composed.zig");
const output = @import("output.zig");
const takes = @import("takes.zig");
const tours = @import("tours.zig");

const limits = core.limits;
const evaluate = runtime.evaluate;
const operators = runtime.operators;
const values = runtime.values;
const unit_tables = compiler.unit.unit_tables;
const CodeRange = unit_tables.CodeRange;
const Composed = composed_module.Composed;
const Flow = compiler.item_flow.Flow;
const Heap = values.Heap;
const Language = core.Language;
const Linked = compiler.story_linked.Linked;
const MessagePiece = unit_tables.MessagePiece;
const Opcode = core.code.Opcode;
const Pack = compiler.pack_image.Pack;
const StartingEnv = compiler.story_starting.Env;
const Target = core.code.Target;
const Tour = tours.Tour;
const Units = compiler.translation_units.Units;
const Value = values.Value;
const alignment = std.mem.Alignment.fromByteUnits(compiler.memory_carver.alignment_max);
const none = compiler.translation_units.none;

/// The takes listed of one line, at most: nobody records more, and a line with several values
/// may have millions.
pub const takes_per_line_max = 256;

/// What a list has in the place of a value that no take has.
const free_value = "[…]";

pub const Row = struct {
    /// The line, a place in the units' `list`.
    unit: u32,
    kind: Kind,
    /// What follows the line ID in the take's name.
    suffix: []const u8 = "",
    /// Its words, a stressed or styled one as `*word*` and a pause as `[pause 0.5 s]`.
    text: []const u8,
    /// Whether the next line goes on from it (§9.3).
    glue: bool,

    pub const Kind = enum {
        take,
        /// The line prints a value that no take has, at least with some of its choices.
        free,
        /// The line has more than `takes_per_line_max`.
        too_many,
    };
};

pub const Takes = struct {
    /// In the order of the units, a line's together.
    rows: []const Row,
    /// The lines that show another language's text, and so have that one's takes.
    untranslated: u32,
};

/// The takes of the lines among `units` in the language of `pack`, or the source's for null.
pub fn collect(arena: Allocator, units: *const Units, pack: ?*const Pack) Allocator.Error!Takes {
    const linked = units.linked;
    const bytes: usize = @intCast(compiler.story_starting.memory_bytes(&linked.tree));
    var starting: StartingEnv = .init(linked, try arena.alignedAlloc(u8, alignment, bytes));
    starting.set_pack(pack);
    var collector: Collector = .{
        .arena = arena,
        .units = units,
        .env = starting.printing(),
        .flow = try compiler.item_flow.work_out(arena, linked),
    };
    const is_printed = try printed_messages(arena, linked);
    var untranslated: u32 = 0;
    for (units.list, 0..) |*unit, index| {
        if (unit.message == none or !is_printed[unit.message]) continue;
        if (pack) |own| if (own.parts.lines[unit.message].language != 0) {
            untranslated += 1;
            continue;
        };
        try collector.add_line(@intCast(index), unit.message);
    }
    return .{ .rows = collector.rows.items, .untranslated = untranslated };
}

/// Which messages of `linked` a step prints: those of its `say` rows, and the titles of its
/// `say` options. A `do` option's title is read, not spoken.
fn printed_messages(arena: Allocator, linked: *const Linked) Allocator.Error![]const bool {
    const tables = &linked.tables;
    const is_printed = try arena.alloc(bool, tables.messages.len);
    @memset(is_printed, false);
    for (tables.code_opcodes, tables.code_operands) |code, operand| {
        const opcode: Opcode = @fromBackingInt(@intCast(code));
        if (opcode == .say) is_printed[operand] = true;
    }
    for (tables.options) |*option| {
        if (option.flags.say and option.title != unit_tables.no_record) {
            is_printed[option.title] = true;
        }
    }
    return is_printed;
}

const Collector = struct {
    arena: Allocator,
    units: *const Units,
    env: StartingEnv,
    flow: Flow,
    rows: std.ArrayList(Row) = .empty,

    fn add_line(collector: *Collector, unit: u32, message: u32) Allocator.Error!void {
        const rows_before: u32 = @intCast(collector.rows.items.len);
        var tour: Tour = .{};
        var free_row: ?Row = null;
        const is_whole = for (0..takes_per_line_max) |_| {
            var composed: Composed = .{};
            const has_text = collector.play(message, &tour, &composed) catch break false;
            if (has_text) {
                const suffix = composed.take.suffix();
                const row: Row = .{
                    .unit = unit,
                    .kind = if (suffix == null) .free else .take,
                    .suffix = try collector.arena.dupe(u8, suffix orelse ""),
                    .text = try text_of(collector.arena, &composed),
                    .glue = composed.glue,
                };
                if (suffix != null) {
                    try collector.rows.append(collector.arena, row);
                } else if (free_row == null) free_row = row;
            }
            if (!tour.advance()) break true;
        } else false;
        if (is_whole) {
            if (free_row) |row| try collector.rows.append(collector.arena, row);
            return;
        }
        const rows = &collector.rows;
        var row: Row = if (rows.items.len > rows_before)
            rows.items[rows_before]
        else
            free_row orelse .{ .unit = unit, .kind = .too_many, .text = "", .glue = false };
        row.kind = .too_many;
        row.suffix = "";
        rows.shrinkRetainingCapacity(rows_before);
        try rows.append(collector.arena, row);
    }

    /// Puts the line together as the tour's round decides; false when it prints nothing.
    fn play(
        collector: *Collector,
        message: u32,
        tour: *Tour,
        composed: *Composed,
    ) error{TooManyTakes}!bool {
        const env = &collector.env;
        const language = env.translation(message);
        const linked = env.lines_of(language);
        const range = linked.tables.messages[message].pieces;
        var round: Round = .{
            .collector = collector,
            .linked = linked,
            .language = language,
            .callable = collector.callable_of(message),
            .pieces = linked.tables.message_pieces[range.start..][0..range.count],
            .tour = tour,
            .layout = .{ .composed = composed },
        };
        for (round.pieces, 0..) |piece, place| {
            round.add(piece, @intCast(place)) catch |failure| switch (failure) {
                error.TooManyTakes => return error.TooManyTakes,
                // An item without the field that the line prints: at run it is an error.
                else => return false,
            };
        }
        composed.normalize();
        return composed.text_count > 0;
    }

    /// The function or routine whose parameters the message `message` reads, or `none`. The
    /// source's line tells: a translation reads the same ones (§10.1.6).
    fn callable_of(collector: *const Collector, message: u32) u32 {
        const linked = collector.units.linked;
        const range = linked.tables.messages[message].pieces;
        return for (linked.tables.message_pieces[range.start..][0..range.count]) |piece| {
            const has_code = switch (piece.kind_of()) {
                .value, .form_if, .form_builtin => piece.code.count > 0,
                .text, .separator, .close, .glue, .broken => false,
            };
            if (has_code) break collector.flow.callables[piece.code.start];
        } else none;
    }

    /// What the variable or the parameter `target` of `callable` may hold.
    fn held_by(collector: *const Collector, target: Target, callable: u32) Held {
        const linked = collector.units.linked;
        const declaration = switch (target.kind) {
            .variable => linked.tables.variables[target.index].declaration.to_int(),
            .parameter => if (callable == none) return .{} else callable + 1 + target.index,
            else => unreachable,
        };
        const value = &collector.flow.values[declaration];
        var held: Held = .{ .is_other = value.is_unknown, .enums = value.enums };
        const enums = collector.env.enums();
        for (collector.flow.enum_declarations, 0..) |enum_declaration, bit| {
            if (value.enums >> @intCast(bit) & 1 == 0) continue;
            held.items_count += enums.items(collector.env.buffers.enum_places[enum_declaration]);
        }
        // A number, or a text.
        held.is_other = held.is_other or held.items_count == 0;
        return held;
    }

    /// The item `place` of those of the enums `held`.
    fn item_of(collector: *const Collector, held: *const Held, place: u32) Item {
        assert(place < held.items_count);
        const enums = collector.env.enums();
        var left = place;
        for (collector.flow.enum_declarations, 0..) |enum_declaration, bit| {
            if (held.enums >> @intCast(bit) & 1 == 0) continue;
            const enum_place = collector.env.buffers.enum_places[enum_declaration];
            const count = enums.items(enum_place);
            if (left < count) return .{ .enum_place = enum_place, .place = left };
            left -= count;
        }
        unreachable;
    }
};

const Held = struct {
    enums: compiler.item_flow.Enums = 0,
    items_count: u32 = 0,
    /// Whether it may hold something else, or nothing tells what.
    is_other: bool = true,
};

const Item = struct { enum_place: u32, place: u32 };

/// One way to put a line together.
const Round = struct {
    collector: *Collector,
    linked: *const Linked,
    /// The language of the line, null for the source's.
    language: ?Language,
    callable: u32,
    pieces: []const MessagePiece,
    tour: *Tour,
    layout: composed_module.Layout,
    /// What it decided so far, for another choice of the same.
    forms: [tours.decisions_max]FormChosen = undefined,
    forms_count: u32 = 0,
    targets: [tours.decisions_max]TargetChosen = undefined,
    targets_count: u32 = 0,

    const FormChosen = struct { piece: MessagePiece, chosen: u32 };
    /// The item is null for another value.
    const TargetChosen = struct { target: Target, item: ?Item };

    const Error = evaluate.Error || composed_module.Error || error{TooManyTakes};

    fn add(round: *Round, piece: MessagePiece, place: u32) Error!void {
        const layout = &round.layout;
        const printing_now = layout.printing();
        switch (piece.kind_of()) {
            .text => if (printing_now) try layout.write(round.linked.strings.get(piece.text)),
            .value => if (printing_now) try round.open_value(piece.code) else layout.begin_silent(),
            .form_if, .form_builtin => if (printing_now)
                try round.open_form(piece, place)
            else
                layout.begin_silent(),
            .separator => layout.next_choice(),
            .close => layout.close(),
            .glue => layout.composed.glue = true,
            .broken => {},
        }
    }

    fn open_value(round: *Round, code: CodeRange) Error!void {
        const layout = &round.layout;
        if (output.pause_of(round.linked, code)) |seconds| {
            try layout.composed.add_pause(round.seconds_of(seconds));
            return layout.begin_marker();
        }
        var buffer: [limits.text_value_bytes_max]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);
        const start = layout.composed.text_count;
        if (!try round.print_value(code, &writer)) {
            layout.composed.take.set_free();
            writer.end = 0;
            writer.writeAll(free_value) catch unreachable;
        }
        try layout.write(writer.buffered());
        layout.begin_value(start);
    }

    /// Writes the value of `code`, and names what it hangs on in the line's take; false for
    /// one that no take has.
    fn print_value(round: *Round, code: CodeRange, writer: *std.Io.Writer) Error!bool {
        const env = &round.collector.env;
        var heap: Heap = .{ .words = env.buffers.heap };
        const value = switch (takes.kind_of(round.linked, code)) {
            .free => return false,
            .constant => try round.value_of(code, &heap),
            .held => |target| held: {
                const item = try round.item_held(target) orelse return false;
                const enums = env.enums();
                const name = enums.item_names[enums.item_starts[item.enum_place] + item.place];
                round.layout.composed.take.add_item(target, name);
                const base = try values.item(&heap, enums, item.enum_place, item.place);
                const operand = round.linked.tables.code_operands[code.start];
                const read: Target = @bitCast(operand);
                if (read.kind != .path) break :held base;
                break :held try env.fields(operand, base, &heap);
            },
        };
        try operators.write_value(.{
            .heap = &heap,
            .enums = env.enums(),
            .format = env.format(round.language),
        }, writer, value);
        return true;
    }

    fn value_of(round: *const Round, code: CodeRange, heap: *Heap) Error!Value {
        const env = &round.collector.env;
        var evaluator: evaluate.Evaluator(StartingEnv) = .init(
            env,
            heap,
            env.buffers.stack,
            env.buffers.ends,
            limits.evaluation_steps_per_starting_value_max,
        );
        evaluator.is_printing = round.language != null;
        return evaluator.run(.{ .start = code.start, .count = code.count });
    }

    /// A pause's seconds, or 0 for one that a run works out.
    fn seconds_of(round: *const Round, code: CodeRange) f32 {
        if (takes.kind_of(round.linked, code) != .constant) return 0;
        var heap: Heap = .{ .words = round.collector.env.buffers.heap };
        const value = round.value_of(code, &heap) catch return 0;
        return switch (value) {
            .whole => |whole| @floatFromInt(whole),
            .decimal => |decimal| decimal,
            else => 0,
        };
    }

    /// The item that `target` holds in this round, or null for another value.
    fn item_held(round: *Round, target: Target) Error!?Item {
        for (round.targets[0..round.targets_count]) |*chosen| {
            if (chosen.target == target) return chosen.item;
        }
        const collector = round.collector;
        const held = collector.held_by(target, round.callable);
        const place = try round.tour.decide(held.items_count + @intFromBool(held.is_other));
        const item = if (place < held.items_count) collector.item_of(&held, place) else null;
        // Each took a decision of the tour, which has no more than there is room for.
        round.targets[round.targets_count] = .{ .target = target, .item = item };
        round.targets_count += 1;
        return item;
    }

    fn open_form(round: *Round, piece: MessagePiece, place: u32) Error!void {
        const layout = &round.layout;
        const choices = takes.choices_at(round.pieces, place);
        const outcomes = if (piece.kind_of() == .form_if) 2 else builtin: {
            const call: core.code.BuiltinCall = @bitCast(piece.builtin);
            const name = core.builtins.builtins[call.builtin].name;
            const is_span = std.mem.eql(u8, name, "@em") or std.mem.eql(u8, name, "@style");
            if (is_span) return layout.begin_span("");
            // Used up, it prints none of its choices.
            break :builtin choices + @intFromBool(std.mem.eql(u8, name, "@once"));
        };
        const chosen = try round.choose(piece, outcomes);
        layout.composed.take.add_choice(chosen, choices);
        layout.begin_choices(chosen);
    }

    fn choose(round: *Round, piece: MessagePiece, outcomes: u32) Error!u32 {
        for (round.forms[0..round.forms_count]) |*form| {
            if (round.is_same(form.piece, piece)) return @min(form.chosen, outcomes - 1);
        }
        const chosen = try round.tour.decide(outcomes);
        // As for `targets`.
        round.forms[round.forms_count] = .{ .piece = piece, .chosen = chosen };
        round.forms_count += 1;
        return chosen;
    }

    /// Whether the two forms choose the same way: a variation that a translation has twice,
    /// or two that ask the same of what doesn't change while the line prints.
    fn is_same(round: *const Round, left: MessagePiece, right: MessagePiece) bool {
        if (left.kind_of() != right.kind_of() or left.builtin != right.builtin) return false;
        if (left.site != right.site) return false;
        if (left.site != unit_tables.no_record) return true;
        const tables = &round.linked.tables;
        if (left.code.count != right.code.count) return false;
        const opcodes = tables.code_opcodes[left.code.start..][0..left.code.count];
        const operands = tables.code_operands[left.code.start..][0..left.code.count];
        const other_opcodes = tables.code_opcodes[right.code.start..][0..right.code.count];
        const other_operands = tables.code_operands[right.code.start..][0..right.code.count];
        if (!std.mem.eql(u32, operands, other_operands)) return false;
        return for (opcodes, other_opcodes) |code, other| {
            if (code != other) break false;
            const opcode: Opcode = @fromBackingInt(@intCast(code));
            // It may roll, or ask the host.
            if (opcode == .call or opcode == .builtin) break false;
        } else true;
    }
};

/// The text of `composed`, with its marks in it.
fn text_of(arena: Allocator, composed: *const Composed) Allocator.Error![]const u8 {
    var text: std.Io.Writer.Allocating = .init(arena);
    write_marked(composed, &text.writer) catch return error.OutOfMemory;
    assert(text.written().len >= composed.text_count);
    return text.written();
}

fn write_marked(composed: *const Composed, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    const text = composed.text[0..composed.text_count];
    const spans = composed.spans[0..composed.spans_count];
    for (0..text.len + 1) |at| {
        for (spans) |span| {
            if (span.start < span.end and span.end == at) try writer.writeByte('*');
        }
        for (composed.pauses[0..composed.pauses_count]) |pause| {
            if (pause.at != at) continue;
            if (pause.seconds > 0) {
                try writer.print("[pause {d} s]", .{pause.seconds});
            } else {
                try writer.writeAll("[pause]");
            }
        }
        for (spans) |span| {
            if (span.start < span.end and span.start == at) try writer.writeByte('*');
        }
        if (at < text.len) try writer.writeByte(text[at]);
    }
}
