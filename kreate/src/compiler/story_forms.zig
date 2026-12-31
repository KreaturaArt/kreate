//! The checks of spec §13.2.3 and §13.2.4 that need to know what a name is (M3.1.5): each
//! reference's form against what it resolved to (§3.4.4), the placement rules a unit can't
//! tell alone, and the items given to typed parameters (§4.5.8). Routines that use
//! themselves and the routine depth are story_routines.zig's.
//!
//! A unit with diagnostics never reaches the link, so a rule a unit checks in its own file is
//! checked here once more for the whole story without a second report.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const unit_module = @import("unit.zig");
const unit_names = @import("unit_names.zig");
const memory_carver = @import("memory_carver.zig");
const story_import = @import("story_import.zig");
const story_diagnostics = @import("story_diagnostics.zig");
const story_tree = @import("story_tree.zig");
const story_resolve = @import("story_resolve.zig");
const unit_builtins = @import("unit_builtins.zig");
const unit_instructions = @import("unit_instructions.zig");

const limits = @import("core").limits;
const Carver = memory_carver.Carver;
const Sink = story_diagnostics.Sink;
const Code = story_diagnostics.Code;
const Place = story_diagnostics.Place;
const DeclarationKind = unit_module.DeclarationKind;
const Reference = unit_module.Reference;
const Imported = story_import.Imported;
const Tree = story_tree.Tree;
const Resolved = story_resolve.Resolved;
const Resolution = story_resolve.Resolution;
const Opcode = unit_instructions.Opcode;
const ParameterWord = unit_module.ParameterWord;
const none = story_tree.none;

/// What the unit tables say of a declaration, by its story index.
pub const Facts = struct {
    /// A function's or a routine's.
    parameters: u32 = 0,
    /// A function declared with `( … )`.
    inputs: bool = false,
    /// A waiting extern routine.
    wait: bool = false,
    /// A bark area (spec §8.8).
    bark: bool = false,
    /// A side cue, and whether a `with` names it.
    side: bool = false,
    joined: bool = false,
    /// A typed parameter's enum, or `none`.
    parameter_enum: u32 = none,
    /// A parameter whose type a word names, `int`: that word.
    parameter_word: ParameterWord = .none,
    /// The whole numbers an `int` parameter takes.
    parameter_range: core.WholeRange = .any,
};

/// The bytes of memory `check` needs for a tree of `declarations`.
pub fn memory_bytes(declarations: u32) u64 {
    var carver: Carver = .counting_only;
    _ = carver.take(Facts, declarations);
    assert(carver.used > 0 or declarations == 0);
    return @max(carver.used, 1);
}

/// Checks every reference of `imported`'s units, as `resolved` resolved them in `tree`, in
/// `memory`, `memory_bytes` long for its declarations. The facts it gathered stay in
/// `memory` for the routine checks (story_routines.zig).
pub fn check(
    imported: *const Imported,
    tree: *const Tree,
    resolved: *const Resolved,
    memory: []align(memory_carver.alignment_max) u8,
    sink: *Sink,
) []const Facts {
    assert(resolved.unit_reference_starts.len == imported.units.len + 1);
    assert(memory.len >= memory_bytes(@intCast(tree.declarations.len)));
    var carver: Carver = .init(memory);
    const facts = carver.take(Facts, @intCast(tree.declarations.len));
    add_facts(imported, tree, facts);
    add_parameter_types(imported, tree, resolved, facts, sink);
    for (0..imported.units.len) |unit_index| {
        const file = imported.units[unit_index].file;
        var context: Context = .{
            .tree = tree,
            .resolved = resolved,
            .sink = sink,
            .facts = facts,
            .unit = imported.unit(@intCast(unit_index)),
            .unit_index = @intCast(unit_index),
            .folder = tree.file_folders[file],
            .path = imported.listing.files[file].path,
        };
        for (context.unit.references, 0..) |reference, local| {
            check_reference(&context, reference, @intCast(local));
        }
        check_this_visit(&context);
        for (context.unit.tables.cues) |cue| check_joins(&context, cue);
    }
    check_side_cues(imported, tree, facts, sink);
    return facts;
}

/// Each function's, routine's, parameter's and cue's facts, from its unit.
fn add_facts(imported: *const Imported, tree: *const Tree, facts: []Facts) void {
    assert(facts.len == tree.declarations.len);
    @memset(facts, .{});
    for (0..imported.units.len) |index| {
        const unit_index: u32 = @intCast(index);
        const unit = imported.unit(unit_index);
        for (unit.declarations, 0..) |declaration, local| {
            if (declaration.kind_of() != .parameter) continue;
            const parameter = tree.story_declaration(unit_index, @intCast(local));
            facts[parameter].parameter_word = declaration.word_of();
            facts[parameter].parameter_range = declaration.range;
        }
        const tables = unit.tables;
        // A unit without diagnostics declares every record's construct.
        for (tables.functions) |function| {
            const fact = &facts[tree.story_declaration(unit_index, function.declaration.to_int())];
            fact.parameters = function.parameters_count;
            fact.inputs = function.flags.inputs;
        }
        for (tables.routines) |routine| {
            const fact = &facts[tree.story_declaration(unit_index, routine.declaration.to_int())];
            fact.parameters = routine.parameters_count;
            fact.wait = routine.flags.wait;
        }
        for (tables.areas) |area| {
            const fact = &facts[tree.story_declaration(unit_index, area.declaration.to_int())];
            fact.bark = area.flags.bark;
        }
        for (tables.cues) |cue| {
            const fact = &facts[tree.story_declaration(unit_index, cue.declaration.to_int())];
            fact.side = cue.flags.side;
        }
    }
}

/// Each typed parameter's enum: its type must name one (spec §13.2.3.8).
fn add_parameter_types(
    imported: *const Imported,
    tree: *const Tree,
    resolved: *const Resolved,
    facts: []Facts,
    sink: *Sink,
) void {
    assert(facts.len == tree.declarations.len);
    for (0..imported.units.len) |index| {
        const unit_index: u32 = @intCast(index);
        const unit = imported.unit(unit_index);
        for (unit.references, 0..) |reference, local| {
            if (reference.form_of() != .parameter_type) continue;
            const resolution = resolved.resolution(unit_index, @intCast(local));
            if (resolution.kind == .unresolved) continue;
            assert(resolution.kind == .declaration);
            const parameter = tree.story_declaration(unit_index, reference.detail);
            assert(tree.declarations[parameter].kind == .parameter);
            if (tree.declarations[resolution.index].kind == .@"enum") {
                facts[parameter].parameter_enum = resolution.index;
                continue;
            }
            const path = imported.listing.files[imported.units[unit_index].file].path;
            const position = unit.position(reference.position);
            const place: Place = .{ .line = position.line, .column = position.column };
            var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
            var writer: std.Io.Writer = .fixed(&buffer);
            const name = tree.strings.get(tree.declarations[resolution.index].name);
            // A name, cut, and a few words fit.
            unit_names.write_quoted(&writer, ".", name) catch unreachable;
            writer.writeAll(" is an item: a parameter's type names an enum") catch unreachable;
            sink.add(path, .argument_type, place, writer.buffered());
        }
    }
}

/// One unit's references being checked.
const Context = struct {
    tree: *const Tree,
    resolved: *const Resolved,
    sink: *Sink,
    facts: []Facts,
    unit: unit_module.Unit,
    unit_index: u32,
    folder: u32,
    path: []const u8,

    fn resolution(context: *const Context, local: u32) Resolution {
        return context.resolved.resolution(context.unit_index, local);
    }

    fn report(context: *Context, reference: Reference, code: Code, message: []const u8) void {
        const position = context.unit.position(reference.position);
        const place: Place = .{ .line = position.line, .column = position.column };
        context.sink.add(context.path, code, place, message);
    }

    /// `'NAME' is a KIND`, then `tail`: what `found` is, and why it doesn't fit.
    fn report_is(
        context: *Context,
        reference: Reference,
        code: Code,
        found: Resolution,
        tail: []const u8,
    ) void {
        assert(tail.len > 0);
        var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);
        // A name, cut, and a few words fit.
        write_is(context.tree, &writer, found) catch unreachable;
        writer.writeAll(tail) catch unreachable;
        context.report(reference, code, writer.buffered());
    }
};

/// `'coins' is a variable`, `'market' is a folder` or `'cards' is a data file`.
fn write_is(tree: *const Tree, writer: *std.Io.Writer, found: Resolution) !void {
    const name, const noun = switch (found.kind) {
        .unresolved, .event => unreachable,
        .declaration => .{
            tree.declarations[found.index].name,
            @tagName(tree.declarations[found.index].kind),
        },
        .folder => .{ tree.folders[found.index].name, "folder" },
        .data_file => .{ tree.data_files[found.index].name, "data file" },
    };
    assert(noun.len > 0);
    try unit_names.write_quoted(writer, "", tree.strings.get(name));
    const article = if (std.mem.indexOfScalar(u8, "aeiou", noun[0]) == null) "a" else "an";
    try writer.print(" is {s} {s}", .{ article, noun });
}

fn check_reference(context: *Context, reference: Reference, local: u32) void {
    const found = context.resolution(local);
    if (found.kind == .unresolved) return;
    const kind: ?DeclarationKind =
        if (found.kind == .declaration) context.tree.declarations[found.index].kind else null;
    switch (reference.form_of()) {
        .value => check_value(context, reference, found, kind),
        .call => check_call(context, reference, found, kind),
        .use, .branch_use => check_use(context, reference, found, kind),
        .target => check_target(context, reference, found, kind),
        .history => if (!is_history(kind)) {
            context.report_is(reference, .reference_form, found, ", which has no history");
        },
        .folder => check_reset(context, reference, found),
        .go => if (kind != .area) {
            context.report_is(reference, .reference_form, found, ": 'go' takes an area");
        },
        .setting => if (kind != .variable) {
            const tail = ": a 'go' setting names a variable of its area";
            context.report_is(reference, .placement, found, tail);
        },
        .with => check_with(context, reference, found, kind),
        .speaker => if (kind != .character) {
            context.report_is(reference, .reference_form, found, ": a speaker is a character");
        },
        .answer_area => if (kind != .area) {
            const tail = ": an 'on' line answers with areas";
            context.report_is(reference, .reference_form, found, tail);
        },
        .answer_key => if (kind != .character and kind != .prop) {
            const tail = ": an 'on' line's key is a character or a prop";
            context.report_is(reference, .reference_form, found, tail);
        },
        .item => if (reference.detail > 0) check_argument(context, reference, local, found),
        .event, .parameter_type => {},
    }
}

/// `@this_visit(x)` of an area, which would always be 1 (§6.5.3): its one argument is the
/// reference right before the built-in, as the code of a call's arguments stands together.
fn check_this_visit(context: *Context) void {
    const tables = &context.unit.tables;
    const this_visit = unit_builtins.ids.get("@this_visit").?;
    assert(tables.code_opcodes.len == tables.code_operands.len);
    if (tables.code_opcodes.len == 0) return;
    for (tables.code_opcodes[1..], tables.code_operands[1..], 1..) |byte, operand, index| {
        const opcode: Opcode = @fromBackingInt(@intCast(byte));
        if (opcode != .builtin) continue;
        const call: unit_instructions.BuiltinCall = @bitCast(operand);
        if (call.builtin != this_visit) continue;
        assert(call.arguments == 1);
        const before: Opcode = @fromBackingInt(@intCast(tables.code_opcodes[index - 1]));
        if (before != .reference) continue;
        const local = tables.code_operands[index - 1];
        const found = context.resolution(local);
        if (found.kind != .declaration) continue;
        if (context.tree.declarations[found.index].kind != .area) continue;
        const reference = context.unit.references[local];
        const tail = ": '@this_visit' of an area is always 1";
        context.report_is(reference, .reference_form, found, tail);
    }
}

fn is_history(kind: ?DeclarationKind) bool {
    return kind == .cue or kind == .option or kind == .area;
}

/// A name read as a value: a variable, a parameter, a function without inputs, a history or
/// data (spec §3.3).
fn check_value(
    context: *Context,
    reference: Reference,
    found: Resolution,
    kind: ?DeclarationKind,
) void {
    assert(found.kind != .unresolved);
    if (found.kind == .data_file) return;
    if (kind == .variable or kind == .parameter or is_history(kind)) return;
    if (kind == .function) {
        if (!context.facts[found.index].inputs) return;
        const tail = ", which takes inputs: call it with '( … )'";
        return context.report_is(reference, .reference_form, found, tail);
    }
    if (kind == .routine) {
        const tail = ", which is used as a row, with '( … )'";
        return context.report_is(reference, .reference_form, found, tail);
    }
    context.report_is(reference, .reference_form, found, ", which isn't read as a value");
}

/// `f(…)` in an expression: a function with inputs, given as many arguments as it takes. A
/// routine there is out of place (spec §13.2.4.2).
fn check_call(
    context: *Context,
    reference: Reference,
    found: Resolution,
    kind: ?DeclarationKind,
) void {
    assert(found.kind != .unresolved);
    if (kind == .function) {
        if (!context.facts[found.index].inputs) {
            const tail = ", which takes no inputs: read it without '( … )'";
            return context.report_is(reference, .reference_form, found, tail);
        }
        return check_arguments(context, reference, found);
    }
    if (kind == .routine) {
        const tail = ", which is used as a row, not inside an expression";
        return context.report_is(reference, .placement, found, tail);
    }
    context.report_is(reference, .reference_form, found, ", which isn't called");
}

/// `r(…)` as a row: a routine, given as many arguments as it takes. A function there would
/// change nothing (spec §5.4), and a waiting routine stands as a row of a cue or an option
/// only (§4.5.7.2).
fn check_use(
    context: *Context,
    reference: Reference,
    found: Resolution,
    kind: ?DeclarationKind,
) void {
    assert(found.kind != .unresolved);
    if (kind == .function) {
        const tail = ", which changes nothing, so it isn't used as a row";
        return context.report_is(reference, .placement, found, tail);
    }
    if (kind != .routine) {
        return context.report_is(reference, .reference_form, found, ", which isn't used as a row");
    }
    check_arguments(context, reference, found);
    if (!context.facts[found.index].wait) return;
    const in_routine = !reference.scope.is_none() and
        context.unit.declarations[reference.scope.to_int()].kind_of() == .routine;
    if (reference.form_of() != .branch_use and !in_routine) return;
    const message = "a waiting use stands in a cue or an option, not in a routine or a branch";
    context.report(reference, .placement, message);
}

/// `'f' takes 2 arguments, not 1`.
fn check_arguments(context: *Context, reference: Reference, found: Resolution) void {
    assert(found.kind == .declaration);
    const parameters = context.facts[found.index].parameters;
    if (reference.detail == parameters) return;
    var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    const name = context.tree.strings.get(context.tree.declarations[found.index].name);
    // A name, cut, and a few words fit.
    unit_names.write_quoted(&writer, "", name) catch unreachable;
    const noun = if (parameters == 1) "argument" else "arguments";
    writer.print(" takes {d} {s}, not {d}", .{ parameters, noun, reference.detail }) catch
        unreachable;
    context.report(reference, .reference_form, writer.buffered());
}

/// An effect sets a variable: not a parameter, a function, a history or data, nor a field
/// (spec §5.3.3, §13.2.4.4).
fn check_target(
    context: *Context,
    reference: Reference,
    found: Resolution,
    kind: ?DeclarationKind,
) void {
    assert(found.kind != .unresolved);
    if (kind == .variable) {
        if (found.names_taken == reference.names_count) return;
        const tail = ": an effect sets the variable, not a field of it";
        return context.report_is(reference, .placement, found, tail);
    }
    context.report_is(reference, .placement, found, ": an effect sets a variable");
}

/// A `@reset` names a folder, not one it is written in (spec §13.2.4.12). The root has no
/// name, so no path finds it.
fn check_reset(context: *Context, reference: Reference, found: Resolution) void {
    assert(found.kind != .unresolved);
    if (found.kind != .folder) {
        return context.report_is(reference, .placement, found, ": '@reset' takes folders");
    }
    assert(found.index != 0);
    var folder = context.folder;
    var steps: u32 = 0;
    while (folder != none) : (folder = context.tree.folders[folder].parent) {
        // A parent comes before its folders, so the chain ends at the root.
        assert(steps < context.tree.folders.len);
        steps += 1;
        if (folder != found.index) continue;
        const message = "'@reset' can't name a folder it is written in";
        return context.report(reference, .placement, message);
    }
}

/// `with` names side cues (spec §4.7.5, §13.2.4.6).
fn check_with(
    context: *Context,
    reference: Reference,
    found: Resolution,
    kind: ?DeclarationKind,
) void {
    assert(found.kind != .unresolved);
    if (kind != .cue) {
        return context.report_is(reference, .reference_form, found, ": 'with' names side cues");
    }
    if (context.facts[found.index].side) {
        context.facts[found.index].joined = true;
        return;
    }
    context.report_is(reference, .placement, found, " without 'side': 'with' names side cues");
}

/// Only a cue that plays joins side cues, each once (spec §4.7.5, §13.2.4.6).
fn check_joins(context: *Context, cue: unit_module.unit_tables.Cue) void {
    const offers = context.unit.tables.offers[cue.offers.start..][0..cue.offers.count];
    var joined: [limits.side_cues_per_cue_max]u32 = undefined;
    var joined_count: u32 = 0;
    for (offers) |offer| {
        if (offer.kind_of() != .join) continue;
        const reference = context.unit.references[offer.index];
        if (cue.flags.side) {
            const message = "a side cue has no 'with' lines: only a cue that plays joins others";
            context.report(reference, .placement, message);
            continue;
        }
        const found = context.resolution(offer.index);
        if (found.kind != .declaration) continue;
        if (std.mem.indexOfScalar(u32, joined[0..joined_count], found.index) != null) {
            var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
            var writer: std.Io.Writer = .fixed(&buffer);
            const name = context.tree.strings.get(context.tree.declarations[found.index].name);
            // A name, cut, and a few words fit.
            unit_names.write_quoted(&writer, "", name) catch unreachable;
            writer.writeAll(" joins this cue already") catch unreachable;
            context.report(reference, .placement, writer.buffered());
            continue;
        }
        // The unit joins no more than the limit.
        joined[joined_count] = found.index;
        joined_count += 1;
    }
}

/// An item argument of a typed parameter is an item of the parameter's enum (spec §4.5.8,
/// §13.2.3.8). Its call's reference stands before it, after the call's other item
/// arguments.
fn check_argument(context: *Context, reference: Reference, local: u32, found: Resolution) void {
    assert(reference.detail > 0);
    var call = local;
    var steps: u32 = 0;
    while (true) {
        // The image holds a call or a use before its item arguments.
        assert(call > 0 and steps < reference.detail);
        steps += 1;
        call -= 1;
        const form = context.unit.references[call].form_of();
        if (form != .item) break;
    }
    const callee = context.resolution(call);
    if (callee.kind != .declaration) return;
    const declaration = context.tree.declarations[callee.index];
    if (declaration.kind != .function and declaration.kind != .routine) return;
    // A count that doesn't match was reported at the call.
    if (reference.detail > context.facts[callee.index].parameters) return;
    const parameter = callee.index + reference.detail;
    assert(context.tree.declarations[parameter].kind == .parameter);
    assert(found.kind == .declaration);
    // A field of an item, `.moth.power`, is checked by its own type (story_keys.zig).
    if (found.names_taken < reference.names_count) return;
    const word = context.facts[parameter].parameter_word;
    if (word != .none) return report_item_argument(context, reference, found, word, parameter);
    const enum_index = context.facts[parameter].parameter_enum;
    if (enum_index == none) return;
    const item = context.tree.declarations[found.index];
    if (item.kind == .item and item.scope == enum_index) return;
    report_argument(context, reference, found, enum_index, parameter);
}

/// `'.adder' is an item: the type of 'amount' is int`.
fn report_item_argument(
    context: *Context,
    reference: Reference,
    found: Resolution,
    word: ParameterWord,
    parameter: u32,
) void {
    const tree = context.tree;
    assert(found.kind == .declaration and word != .none);
    var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    const declaration = tree.declarations[found.index];
    // Two names, cut, and a few words fit.
    unit_names.write_quoted(&writer, ".", tree.strings.get(declaration.name)) catch unreachable;
    const noun = if (declaration.kind == .item) "an item" else "an enum";
    writer.print(" is {s}: the type of ", .{noun}) catch unreachable;
    const name = tree.strings.get(tree.declarations[parameter].name);
    unit_names.write_quoted(&writer, "", name) catch unreachable;
    writer.print(" is {t}", .{word}) catch unreachable;
    context.report(reference, .argument_type, writer.buffered());
}

/// `'.adder' is no item of 'OutcomeId', the type of 'outcome'`.
fn report_argument(
    context: *Context,
    reference: Reference,
    found: Resolution,
    enum_index: u32,
    parameter: u32,
) void {
    const tree = context.tree;
    assert(found.kind == .declaration);
    var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    const strings = tree.strings;
    // Three names, cut, and a few words fit.
    unit_names.write_quoted(&writer, ".", strings.get(tree.declarations[found.index].name)) catch
        unreachable;
    writer.writeAll(" is no item of ") catch unreachable;
    unit_names.write_quoted(&writer, "", strings.get(tree.declarations[enum_index].name)) catch
        unreachable;
    writer.writeAll(", the type of ") catch unreachable;
    unit_names.write_quoted(&writer, "", strings.get(tree.declarations[parameter].name)) catch
        unreachable;
    context.report(reference, .argument_type, writer.buffered());
}

/// A side cue that no `with` names never plays (spec §4.7.5, §13.2.4.6).
fn check_side_cues(
    imported: *const Imported,
    tree: *const Tree,
    facts: []const Facts,
    sink: *Sink,
) void {
    assert(facts.len == tree.declarations.len);
    for (tree.declarations, facts) |declaration, fact| {
        if (declaration.kind != .cue or !fact.side or fact.joined) continue;
        var buffer: [story_diagnostics.message_bytes_max]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);
        // A name, cut, and a few words fit.
        writer.writeAll("no 'with' names the side cue ") catch unreachable;
        unit_names.write_quoted(&writer, "", tree.strings.get(declaration.name)) catch unreachable;
        const path = imported.listing.files[declaration.file].path;
        sink.add(path, .placement, declaration.place, writer.buffered());
    }
}
