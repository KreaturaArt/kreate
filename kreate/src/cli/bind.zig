//! `kreate bind --zig [DIR] [--strict] [-o FILE]` (spec §11.3.3, §11.4.1): checks as `kreate check`
//! does, then writes the story's Zig bindings, to standard output without `-o`. They are a
//! file of declarations, made on `kreate.bindings`:
//!
//! - every story enum as a Zig `enum`, its items in order;
//! - `Level`, an item per level folder;
//! - `Character`, `Prop` and `Actor`, either of the two, an item per path;
//! - `Area`, an item per path, and `AreaSettings`, its payload the area's variables;
//! - `HappenEvent`, a field per item, its payload the settings its event carries (§3.6.5);
//! - `Language`, the codes of the manifest, and `packs`, the bytes of each one's pack;
//! - `DataFile` and `data`, each data file with its schema's types (bind_data.zig);
//! - `Bound(Context, Host)`, the story a core plays, with the types of its externs.
//!
//! An extern's parameter without a type, or a function whose fallback has none Zig can
//! hold, is an error with its place: nothing is written. With `--strict`, a `Host` that lacks
//! an extern doesn't compile.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const kreate = @import("kreate");
const Context = @import("context.zig").Context;
const story = @import("story.zig");
const krtest_check = kreate.krtest_check;
const bind_data = @import("bind_data.zig");
const Status = @import("root.zig").Status;

const Allocator = std.mem.Allocator;
const Writer = std.Io.Writer;
const Linked = kreate.Linked;
const Type = compiler.story_types.Type;
const Field = compiler.story_event_data.Field;
const Path = compiler.story_state_keys.Path;
const Range = compiler.unit.unit_tables.Range;
const none = std.math.maxInt(u32);

/// The names the written file takes for itself: no story enum may have one.
const taken = [_][]const u8{
    "std",      "kreate", "names",        "story",    "Level",     "HappenEvent",
    "DataFile", "data",   "Bound",        "image",    "Character", "Prop",
    "Actor",    "Area",   "AreaSettings", "Language", "packs",     "Texts",
};

const usage = "usage: kreate bind --zig [DIR] [--strict] [-o FILE]\n";

pub fn bind(context: *const Context, arguments: []const []const u8) Status {
    var path: ?[]const u8 = null;
    var output: ?[]const u8 = null;
    var zig = false;
    var strict = false;
    var index: u32 = 0;
    while (index < arguments.len) : (index += 1) {
        const argument = arguments[index];
        if (std.mem.eql(u8, argument, "-o") and index + 1 < arguments.len and output == null) {
            index += 1;
            output = arguments[index];
        } else if (std.mem.eql(u8, argument, "--zig")) {
            zig = true;
        } else if (std.mem.eql(u8, argument, "--strict")) {
            strict = true;
        } else if (path == null and !std.mem.startsWith(u8, argument, "-")) {
            path = argument;
        } else {
            context.err.writeAll(usage) catch {};
            return .usage;
        }
    }
    if (!zig) {
        context.err.writeAll(usage) catch {};
        return .usage;
    }
    const linking = story.read_and_link(context, path orelse ".") orelse return .failed;
    const bytes = bytes_of(context, &linking, strict) catch {
        context.err.writeAll("kreate: no memory for the bindings\n") catch {};
        return .failed;
    } orelse return .failed;
    const file = output orelse {
        context.out.writeAll(bytes) catch return .failed;
        return .ok;
    };
    context.cwd.writeFile(context.io, .{ .sub_path = file, .data = bytes }) catch |failure| {
        context.err.print("kreate: can't write '{s}': {t}\n", .{ file, failure }) catch {};
        return .failed;
    };
    return .ok;
}

/// The bindings' file, or null when the story has none: then its problems were written.
fn bytes_of(
    context: *const Context,
    linking: *const kreate.Linking,
    strict: bool,
) Allocator.Error!?[]const u8 {
    var text: Writer.Allocating = .init(context.arena);
    var binding: Binding = .{
        .arena = context.arena,
        .linked = linking.linked.?,
        .types = linking.types,
        .fields = try krtest_check.fields_of(context.arena, linking),
        .writer = &text.writer,
        .err = context.err,
        .strict = strict,
    };
    // The writer only fails for want of memory.
    write_file(&binding) catch return error.OutOfMemory;
    if (binding.problems > 0) return null;
    assert(text.written().len > 0);
    return text.written();
}

/// A bindings file being written.
pub const Binding = struct {
    pub const Error = Writer.Error || Allocator.Error;

    arena: Allocator,
    linked: *const Linked,
    /// Each declaration's type.
    types: []const Type,
    fields: []const Field,
    writer: *Writer,
    err: *Writer,
    /// Whether `Host` must declare every extern.
    strict: bool,
    problems: u32 = 0,

    fn name_of(binding: *const Binding, declaration: u32) []const u8 {
        const tree = &binding.linked.tree;
        return tree.strings.get(tree.declarations[declaration].name);
    }

    /// A problem at `declaration`, written as a diagnostic: `story.krt:3:5: message`.
    fn report(
        binding: *Binding,
        declaration: u32,
        comptime format: []const u8,
        arguments: anytype,
    ) void {
        const found = binding.linked.tree.declarations[declaration];
        const path = binding.linked.files[found.file].path;
        const place = found.place;
        binding.problems += 1;
        binding.err.print("{s}:{d}:{d}: ", .{ path, place.line, place.column }) catch {};
        binding.err.print(format ++ "\n", arguments) catch {};
    }
};

fn write_file(binding: *Binding) Binding.Error!void {
    const writer = binding.writer;
    assert(binding.types.len == binding.linked.tree.declarations.len);
    try writer.writeAll(
        \\//! Written by `kreate bind --zig` from the linked story (spec §11.3.3). Every build
        \\//! writes it anew: don't edit it, and don't check it in.
        \\
        \\const std = @import("std");
        \\pub const kreate = @import("kreate");
        \\
        \\/// The linked story, as `kreate.addStory` embeds it, for `kreate.load`.
        \\pub fn image() []const u8 {
        \\    return @embedFile("linked_story");
        \\}
        \\
        \\
    );
    try write_enums(binding);
    try write_languages(binding);
    try write_levels(binding);
    try write_actors(binding);
    try write_areas(binding);
    try write_events(binding);
    try bind_data.write_types(binding);
    try writer.writeAll(
        \\/// The story, played by a core whose `Host` declares a `pub` function for each extern
        \\/// it implements: `context` comes first, then the extern's parameters. An extern it
        \\
    );
    try writer.writeAll(if (binding.strict)
        "/// doesn't declare is a compile error: the build is strict.\n"
    else
        "/// doesn't declare is unbound, and its fallback runs.\n");
    try writer.writeAll(
        \\pub fn Bound(comptime Context: type, comptime Host: type) type {
        \\    return kreate.bindings.Bound(names, Context, Host);
        \\}
        \\
        \\/// The story's text templates, rendered with no story running; `Bound.texts` has a
        \\/// playing story's.
        \\pub const Texts = kreate.bindings.Texts(names);
        \\
        \\const names: kreate.bindings.Names = .{
        \\    .level = Level,
        \\    .actor = Actor,
        \\    .area = Area,
        \\    .area_settings = AreaSettings,
        \\    .event = HappenEvent,
        \\    .language = Language,
        \\
    );
    if (binding.linked.languages.len > 1) try writer.writeAll("    .packs = packs,\n");
    if (binding.strict) try writer.writeAll("    .strict = true,\n");
    try write_enum_names(binding);
    try write_functions(binding);
    try write_routines(binding);
    try bind_data.write_names(binding);
    try writer.writeAll("};\n");
}

/// `{` or, for an empty list, all of it.
fn write_open(writer: *Writer, count: u32) Writer.Error!void {
    try writer.writeAll(if (count == 0) "{};\n\n" else "{\n");
}

fn write_enums(binding: *Binding) Writer.Error!void {
    const writer = binding.writer;
    const declarations = binding.linked.tree.declarations;
    for (declarations, 0..) |declaration, index| {
        if (declaration.kind != .@"enum") continue;
        const enum_index: u32 = @intCast(index);
        const name = binding.name_of(enum_index);
        for (taken) |other| {
            if (!std.mem.eql(u8, name, other)) continue;
            binding.report(enum_index, "the bindings have a '{s}' of their own: " ++
                "give the enum another name", .{name});
        }
        var items: u32 = 0;
        for (declarations) |item| {
            if (item.kind == .item and item.scope == enum_index) items += 1;
        }
        try writer.print("pub const {f} = enum ", .{std.zig.fmtId(name)});
        try write_open(writer, items);
        if (items == 0) continue;
        for (declarations, 0..) |item, item_index| {
            if (item.kind != .item or item.scope != enum_index) continue;
            const item_name = binding.name_of(@intCast(item_index));
            try writer.print("    {f},\n", .{std.zig.fmtIdP(item_name)});
        }
        try writer.writeAll("};\n\n");
    }
}

/// The languages by their codes, the source language first, and the bytes of the others' packs
/// where `kreate.addStory` puts what `kreate build` writes.
fn write_languages(binding: *Binding) Writer.Error!void {
    const writer = binding.writer;
    const languages = binding.linked.languages;
    try writer.writeAll("/// The story's languages, the one it is written in first, for " ++
        "`Bound.set_language`.\npub const Language = enum {\n");
    for (languages) |*language| try writer.print("    {f},\n", .{fmt_code(language)});
    if (languages.len == 0) {
        try writer.print("    {s},\n", .{kreate.languages.source_code(binding.linked)});
    }
    try writer.writeAll("};\n\n");
    if (languages.len < 2) return;
    try writer.writeAll("/// The language packs, as `kreate.addStory` embeds them.\n" ++
        "pub const packs = struct {\n");
    for (languages[1..]) |*language| {
        try writer.print("    pub const {f} = @embedFile(\"packs/story.{s}.kreate\");\n", .{
            fmt_code(language), language.text(),
        });
    }
    try writer.writeAll("};\n\n");
}

fn fmt_code(language: *const @import("core").languages.Code) std.zig.FormatId {
    return std.zig.fmtId(language.text());
}

/// The root's folders: the levels a host names (§8.9.1).
fn write_levels(binding: *Binding) Writer.Error!void {
    const tree = &binding.linked.tree;
    const writer = binding.writer;
    var levels: u32 = 0;
    for (tree.folders) |folder| {
        if (folder.parent == 0) levels += 1;
    }
    try writer.writeAll("/// The story's levels, for `Bound.set_level`.\npub const Level = enum ");
    try write_open(writer, levels);
    if (levels == 0) return;
    for (tree.folders) |folder| {
        if (folder.parent != 0) continue;
        try writer.print("    {f},\n", .{std.zig.fmtIdP(tree.strings.get(folder.name))});
    }
    try writer.writeAll("};\n\n");
}

/// The characters and the props, each by its path (§8.7.1).
fn write_actors(binding: *Binding) Writer.Error!void {
    const writer = binding.writer;
    try writer.writeAll("/// The story's characters, for `Bound.near`.\n" ++
        "pub const Character = enum ");
    try write_paths(binding, .character);
    try writer.writeAll("/// The story's props, for `Bound.enter`.\npub const Prop = enum ");
    try write_paths(binding, .prop);
    try writer.writeAll(
        \\/// A character or a prop, for `Bound.talk` and `Bound.use`.
        \\pub const Actor = union(enum) {
        \\    character: Character,
        \\    prop: Prop,
        \\};
        \\
        \\
    );
}

fn write_paths(binding: *Binding, kind: compiler.unit.DeclarationKind) Writer.Error!void {
    const tree = &binding.linked.tree;
    const writer = binding.writer;
    var actors: u32 = 0;
    for (tree.declarations) |declaration| {
        if (declaration.kind == kind) actors += 1;
    }
    try write_open(writer, actors);
    if (actors == 0) return;
    for (tree.declarations, 0..) |declaration, index| {
        if (declaration.kind != kind) continue;
        try writer.writeAll("    ");
        try write_path_id(tree, @intCast(index), writer);
        try writer.writeAll(",\n");
    }
    try writer.writeAll("};\n\n");
}

/// The areas, each by its path, in the order of their records, and the variables of each
/// that a start may set (§11.1.1).
fn write_areas(binding: *Binding) Writer.Error!void {
    const writer = binding.writer;
    const tree = &binding.linked.tree;
    const areas = binding.linked.tables.areas;
    try writer.writeAll("/// The story's areas, for `Bound.start` and `Bound.would_play`.\n" ++
        "pub const Area = enum ");
    try write_open(writer, @intCast(areas.len));
    for (areas) |area| {
        try writer.writeAll("    ");
        try write_path_id(tree, area.declaration.to_int(), writer);
        try writer.writeAll(",\n");
    }
    if (areas.len > 0) try writer.writeAll("};\n\n");
    try writer.writeAll("/// Each area's variables, for `Bound.start_with`: one left null " ++
        "starts as written.\npub const AreaSettings = union(Area) ");
    try write_open(writer, @intCast(areas.len));
    if (areas.len == 0) return;
    for (areas) |area| {
        try writer.writeAll("    ");
        try write_path_id(tree, area.declaration.to_int(), writer);
        try write_area_settings(binding, area.variables);
        try writer.writeAll(",\n");
    }
    try writer.writeAll("};\n\n");
}

/// `: struct { … }`, an optional field per variable whose type Zig can hold, or nothing when
/// the area has none.
fn write_area_settings(binding: *Binding, variables: Range) Writer.Error!void {
    const writer = binding.writer;
    const records = binding.linked.tables.variables[variables.start..][0..variables.count];
    var count: u32 = 0;
    for (records) |variable| {
        const declaration = variable.declaration.to_int();
        const the_type = binding.types[declaration];
        if (!has_type(the_type)) continue;
        if (count == 0) try writer.writeAll(": struct {\n");
        count += 1;
        try writer.print("        {f}: ?", .{std.zig.fmtIdP(binding.name_of(declaration))});
        const written = try write_type(binding, the_type, true);
        assert(written);
        try writer.writeAll(" = null,\n");
    }
    if (count > 0) try writer.writeAll("    }");
}

/// The path of `declaration` as an enum's item: `@"map.ferry"`.
fn write_path_id(
    tree: *const compiler.story_tree.Tree,
    declaration: u32,
    writer: *Writer,
) Writer.Error!void {
    var buffer: [Path.bytes_max]u8 = undefined;
    var path_writer: Writer = .fixed(&buffer);
    const path: Path = .of(tree, declaration);
    try path.write(tree, &path_writer);
    try writer.print("{f}", .{std.zig.fmtIdP(path_writer.buffered())});
}

fn write_events(binding: *Binding) Writer.Error!void {
    const declarations = binding.linked.tree.declarations;
    const writer = binding.writer;
    var items: u32 = 0;
    for (declarations) |declaration| {
        if (declaration.kind == .item) items += 1;
    }
    try writer.writeAll(
        \\/// Every item, with the settings its event carries, for `Bound.happen` and `Bound.use`.
        \\pub const HappenEvent = union(enum) 
    );
    try write_open(writer, items);
    if (items == 0) return;
    for (declarations, 0..) |declaration, index| {
        if (declaration.kind != .item) continue;
        const item: u32 = @intCast(index);
        try writer.print("    {f}", .{std.zig.fmtIdP(binding.name_of(item))});
        try write_settings(binding, item);
        try writer.writeAll(",\n");
    }
    try writer.writeAll("};\n\n");
}

/// `: struct { … }`, a field per setting of `item`'s event, or nothing when it has none.
fn write_settings(binding: *Binding, item: u32) Writer.Error!void {
    const writer = binding.writer;
    var count: u32 = 0;
    for (binding.fields) |field| {
        if (field.item != item) continue;
        if (count == 0) try writer.writeAll(": struct {\n");
        count += 1;
        try writer.print("        {f}: ", .{std.zig.fmtIdP(field.name)});
        if (field.optional) try writer.writeAll("?");
        // The link refuses a field no setting can hold.
        const written = try write_type(binding, field.type.?, field.many);
        assert(written);
        try writer.writeAll(if (field.optional) " = null,\n" else ",\n");
    }
    if (count > 0) try writer.writeAll("    }");
}

fn write_enum_names(binding: *Binding) Writer.Error!void {
    const writer = binding.writer;
    try writer.writeAll("    .enums = &.{");
    var count: u32 = 0;
    for (binding.linked.tree.declarations, 0..) |declaration, index| {
        if (declaration.kind != .@"enum") continue;
        if (count == 0) try writer.writeAll("\n");
        count += 1;
        const name = binding.name_of(@intCast(index));
        try writer.print("        .{{ .name = \"{s}\", .type = {f} }},\n", .{
            name,
            std.zig.fmtId(name),
        });
    }
    try writer.writeAll(if (count == 0) "},\n" else "    },\n");
}

fn write_functions(binding: *Binding) Writer.Error!void {
    const writer = binding.writer;
    try writer.writeAll("    .functions = &.{");
    var count: u32 = 0;
    for (binding.linked.tables.functions) |function| {
        if (!function.flags.@"extern") continue;
        if (count == 0) try writer.writeAll("\n");
        count += 1;
        const owner = function.declaration.to_int();
        try write_extern(binding, owner, function.parameters_count);
        try writer.writeAll(", .result = ");
        if (!try write_type(binding, binding.types[owner], true)) {
            binding.report(owner, "'{s}' gives no type a Zig host can return: a number, a " ++
                "truth value, a text or items of one enum", .{
                binding.name_of(owner),
            });
        }
        try writer.writeAll(" },\n");
    }
    try writer.writeAll(if (count == 0) "},\n" else "    },\n");
}

fn write_routines(binding: *Binding) Writer.Error!void {
    const writer = binding.writer;
    try writer.writeAll("    .routines = &.{");
    var count: u32 = 0;
    for (binding.linked.tables.routines) |routine| {
        if (!routine.flags.@"extern") continue;
        if (count == 0) try writer.writeAll("\n");
        count += 1;
        try write_extern(binding, routine.declaration.to_int(), routine.parameters_count);
        try writer.writeAll(" },\n");
    }
    try writer.writeAll(if (count == 0) "},\n" else "    },\n");
}

/// `.{ .path = "deck_count", .parameters = &.{CardKind}`, open.
fn write_extern(binding: *Binding, owner: u32, parameters_count: u32) Writer.Error!void {
    const writer = binding.writer;
    const tree = &binding.linked.tree;
    assert(owner + parameters_count < tree.declarations.len);
    const path: Path = .of(tree, owner);
    try writer.writeAll("        .{ .path = \"");
    try path.write(tree, writer);
    try writer.writeAll("\", .parameters = &.{");
    // Its parameters are the declarations right after it.
    if (parameters_count > 1) try writer.writeAll(" ");
    for (owner + 1..owner + 1 + parameters_count) |index| {
        const parameter: u32 = @intCast(index);
        assert(tree.declarations[parameter].kind == .parameter);
        if (parameter > owner + 1) try writer.writeAll(", ");
        if (binding.types[parameter].kind == .whole) {
            const range = binding.linked.parameter_types[parameter].range;
            try writer.writeAll(@tagName(range.word()));
            continue;
        }
        if (try write_type(binding, binding.types[parameter], false)) continue;
        binding.report(parameter, "the parameter '{s}' of the extern '{s}' has no type: " ++
            "a Zig host needs one", .{
            binding.name_of(parameter),
            binding.name_of(owner),
        });
    }
    try writer.writeAll(if (parameters_count > 1) " }" else "}");
}

/// Whether Zig can hold a value of `the_type`.
fn has_type(the_type: Type) bool {
    return switch (the_type.kind) {
        .whole, .decimal, .truth, .text => true,
        // The items of several enums, or an empty set of no enum, have none.
        .set => the_type.index != none,
        .unknown, .plural, .data => false,
    };
}

/// The Zig type of `the_type`, and whether it has one: `many` items are an `EnumSet`.
fn write_type(binding: *Binding, the_type: Type, many: bool) Writer.Error!bool {
    const writer = binding.writer;
    if (!has_type(the_type)) return false;
    switch (the_type.kind) {
        .whole => try writer.writeAll("i32"),
        .decimal => try writer.writeAll("f32"),
        .truth => try writer.writeAll("bool"),
        .text => try writer.writeAll("[]const u8"),
        .set => {
            const name = std.zig.fmtId(binding.name_of(the_type.index));
            if (many) try writer.print("std.EnumSet({f})", .{name}) else try name.format(writer);
        },
        .unknown, .plural, .data => unreachable,
    }
    return true;
}
