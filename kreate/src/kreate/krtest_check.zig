//! A story test checked against the linked story before it runs (spec §11.2, §8.7.7): what
//! each command names is there, and of the kind the command takes; each value an item takes
//! is an item of the story; and each setting a `send` or a `start` gives is one the event's
//! data, or the area, has, of its type. The settings of an item whose case carries no event
//! data are the run's to check, against the areas that answer it (§8.7.7). A problem is a
//! link error of the test, written as `PATH:LINE: message`, and a test with one doesn't run.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const kreate = @import("root.zig");
const krtest_read = @import("krtest_read.zig");

const Story = kreate.Story;
const Script = krtest_read.Script;
const Value = krtest_read.Value;
const Named = krtest_read.Named;
const Field = compiler.story_event_data.Field;
const Type = compiler.story_types.Type;
const Kind = Type.Kind;
const Entry = compiler.story_state_keys.Entry;
const Writer = std.Io.Writer;
const story_resolve = compiler.story_resolve;
const alignment = std.mem.Alignment.fromByteUnits(kreate.alignment_max);

/// What a check reads: the story, fresh, and the settings each item's event carries.
pub const Checking = struct {
    story: *const Story,
    fields: []const Field,
    /// The test's path, as its problems name it; null in a console, whose problems are of the
    /// line just typed.
    path: ?[]const u8,
    writer: *Writer,
    problems: u32 = 0,

    fn report(
        checking: *Checking,
        line: u32,
        comptime format: []const u8,
        arguments: anytype,
    ) void {
        assert(line >= 1);
        checking.problems += 1;
        if (checking.path) |path| checking.writer.print("{s}:{d}: ", .{ path, line }) catch {};
        checking.writer.print(format ++ "\n", arguments) catch {};
    }
};

/// The settings each item's event carries in the story of `linking` (§3.6.5), from `arena`.
pub fn fields_of(
    arena: std.mem.Allocator,
    linking: *const kreate.Linking,
) std.mem.Allocator.Error![]const Field {
    const event_data = compiler.story_event_data;
    const linked = linking.linked.?;
    const scratch_bytes = event_data.memory_bytes(linking.imported);
    const scratch = try arena.alignedAlloc(u8, alignment, @intCast(scratch_bytes));
    const count = event_data.collect_fields(linking.imported, &linked.tree, scratch, null);
    const fields = try arena.alloc(Field, count);
    const collected = event_data.collect_fields(linking.imported, &linked.tree, scratch, fields);
    assert(collected == count);
    return fields;
}

/// Checks every command of `script`; the count of problems.
pub fn check(checking: *Checking, script: *const Script) u32 {
    assert(script.failures().len == 0);
    for (script.list()) |command| check_command(checking, command);
    return checking.problems;
}

pub fn check_command(checking: *Checking, command: krtest_read.Command) void {
    const line = command.line;
    switch (command.action) {
        .level => |maybe_path| if (maybe_path) |path| {
            const target = story_resolve.find_path(&checking.story.linked.tree, path);
            if (target == null or target.?.kind != .folder) {
                checking.report(line, "'{s}' names no folder: 'level' takes a level", .{path});
            }
        },
        .start => |start| check_start(checking, line, start),
        .send => |send| check_send(checking, line, send),
        .set => |set| check_set(checking, line, set),
        .language => |code| if (!kreate.languages.has(checking.story.linked, code)) {
            checking.report(line, "'{s}' is no language of the story's", .{code});
        },
        .seen => |path| if (kreate.reads.find_history(checking.story, path) == null) {
            checking.report(line, "'{s}' names no area, cue or option", .{path});
        },
        .data => |data| {
            const target = story_resolve.find_path(&checking.story.linked.tree, data.path);
            if (target == null or target.?.kind != .data_file) {
                checking.report(line, "'{s}' names no data file", .{data.path});
            } else if (!is_test_file(data.file)) {
                checking.report(line, "'{s}' is no file of the story's 'tests/'", .{data.file});
            }
        },
        .expect_var => |named| check_expect_var(checking, line, named),
        .expect_call => |call| {
            if (find_extern(checking.story, call.name, .routine) == null) {
                checking.report(line, "'{s}' names no extern routine", .{call.name});
            }
            for (call.arguments) |argument| check_item(checking, line, argument);
        },
        .expect_line => |expected| if (expected.speaker) |speaker| {
            if (!is_kind(checking.story, speaker, .character)) {
                checking.report(line, "'{s}' names no character", .{speaker});
            }
        },
        .expect_render => |render| check_render(checking, line, render),
        .seed, .@"resume", .pick_title, .pick_number, .save, .load => {},
        .expect_options, .expect_ended => {},
    }
}

/// Whether `path` leads from the story's folder into its `tests/`, and stays there.
fn is_test_file(path: []const u8) bool {
    if (!std.mem.startsWith(u8, path, "tests/")) return false;
    var parts = std.mem.splitScalar(u8, path, '/');
    while (parts.next()) |part| {
        if (part.len == 0 or std.mem.eql(u8, part, "..")) return false;
    }
    return true;
}

fn is_kind(story: *const Story, path: []const u8, kind: compiler.unit.DeclarationKind) bool {
    const declaration = story.find_declaration(path) orelse return false;
    return story.linked.tree.declarations[declaration].kind == kind;
}

/// The record of the extern routine or function at `path`, if there is one.
fn find_extern(
    story: *const Story,
    path: []const u8,
    kind: compiler.unit.DeclarationKind,
) ?u32 {
    assert(kind == .routine or kind == .function);
    const declaration = story.find_declaration(path) orelse return null;
    const tables = &story.linked.tables;
    if (kind == .routine) {
        for (tables.routines, 0..) |routine, record| {
            if (routine.declaration.to_int() != declaration) continue;
            return if (routine.flags.@"extern") @intCast(record) else null;
        }
        return null;
    }
    for (tables.functions, 0..) |function, record| {
        if (function.declaration.to_int() != declaration) continue;
        return if (function.flags.@"extern") @intCast(record) else null;
    }
    return null;
}

fn check_start(checking: *Checking, line: u32, start: krtest_read.Start) void {
    const story = checking.story;
    const area = story.find_area(start.path) orelse {
        checking.report(line, "'{s}' names no area", .{start.path});
        return;
    };
    const linked = story.linked;
    const tree = &linked.tree;
    const namespace = tree.declaration_namespace(linked.tables.areas[area].declaration.to_int());
    for (start.settings) |setting| {
        check_item(checking, line, setting.value);
        const id = tree.find_string(setting.name);
        const target = if (id) |it| tree.find(namespace, it) else null;
        const is_variable = target != null and target.?.kind == .declaration and
            tree.declarations[target.?.index].kind == .variable;
        if (!is_variable) {
            checking.report(line, "the area '{s}' has no variable '{s}'", .{
                start.path,
                setting.name,
            });
            continue;
        }
        const record = story.starting.buffers.records[target.?.index];
        const kind = linked.variable_kinds[record];
        if (!fits(setting.value, kind)) {
            checking.report(line, "'{s}' holds {s}, not {s}", .{
                setting.name,
                noun_of_kind(kind),
                noun_of_value(setting.value),
            });
        }
    }
}

fn check_send(checking: *Checking, line: u32, send: krtest_read.Send) void {
    const story = checking.story;
    if (send.actor) |actor| {
        if (!is_kind(story, actor, .character) and !is_kind(story, actor, .prop)) {
            checking.report(line, "'{s}' names no actor: a character or a prop", .{actor});
        } else if (send.event == .near and is_kind(story, actor, .prop)) {
            checking.report(line, "'near' takes a character, not the prop '{s}'", .{actor});
        } else if (send.event == .enter and is_kind(story, actor, .character)) {
            checking.report(line, "'enter' takes a prop, not the character '{s}'", .{actor});
        }
    }
    for (send.settings) |setting| check_item(checking, line, setting.value);
    const name = send.item orelse return;
    const item = story.find_item(name) orelse {
        checking.report(line, "'.{s}' is no item of the story", .{name});
        return;
    };
    // Without event data, the settings are checked against the answering areas as the
    // event is sent (§8.7.7).
    const has_data = for (checking.fields) |field| {
        if (field.item == item) break true;
    } else false;
    if (!has_data) return;
    for (send.settings) |setting| check_setting(checking, line, name, item, setting);
}

/// A setting of `.name`'s event: one of its data's fields, of its type (§8.7.7).
fn check_setting(checking: *Checking, line: u32, name: []const u8, item: u32, setting: Named) void {
    const tree = &checking.story.linked.tree;
    for (checking.fields) |field| {
        if (field.item != item or !std.mem.eql(u8, field.name, setting.name)) continue;
        // A field no setting can hold, the link reported.
        const expected = field.type orelse return;
        const other_item = if (expected.kind == .set and
            expected.index != compiler.story_tree.none)
            item_outside_enum(checking.story, &setting.value, expected.index)
        else
            null;
        if (fits(setting.value, expected.kind) and other_item == null) return;
        if (expected.kind == .set and expected.index != compiler.story_tree.none) {
            const enum_name = tree.strings.get(tree.declarations[expected.index].name);
            if (other_item) |other| {
                checking.report(line, "'{s}' takes items of {s}, not '.{s}'", .{
                    setting.name,
                    enum_name,
                    other,
                });
                return;
            }
            checking.report(line, "'{s}' takes items of {s}, not {s}", .{
                setting.name,
                enum_name,
                noun_of_value(setting.value),
            });
            return;
        }
        checking.report(line, "'{s}' takes {s}, not {s}", .{
            setting.name,
            noun_of_kind(expected.kind),
            noun_of_value(setting.value),
        });
        return;
    }
    checking.report(line, "'.{s}' carries no setting '{s}'", .{ name, setting.name });
}

/// The first item `value` names that isn't one of the enum's.
fn item_outside_enum(story: *const Story, value: *const Value, enum_declaration: u32) ?[]const u8 {
    for (value.named_items()) |name| {
        const item = story.find_item(name) orelse return name;
        if (story.linked.tree.declarations[item].scope != enum_declaration) return name;
    }
    return null;
}

fn check_set(checking: *Checking, line: u32, set: krtest_read.Set) void {
    const story = checking.story;
    check_item(checking, line, set.value);
    for (set.arguments orelse &.{}) |argument| check_item(checking, line, argument);
    if (find_extern(story, set.path, .function)) |function| {
        // A result of another type is a run-time error (§13.3.6): it is caught here.
        const kind = story.linked.function_kinds[function];
        if (!fits(set.value, kind)) {
            checking.report(line, "'{s}' gives {s}, not {s}", .{
                set.path,
                noun_of_kind(kind),
                noun_of_value(set.value),
            });
        }
        return;
    }
    if (set.arguments != null) {
        checking.report(line, "'{s}' names no extern function", .{set.path});
        return;
    }
    const variable = story.find_variable(set.path) orelse {
        checking.report(line, "'{s}' names no variable or extern function", .{set.path});
        return;
    };
    const kind = story.linked.variable_kinds[variable];
    if (!fits(set.value, kind)) {
        checking.report(line, "'{s}' holds {s}, not {s}", .{
            set.path,
            noun_of_kind(kind),
            noun_of_value(set.value),
        });
    }
}

fn check_expect_var(checking: *Checking, line: u32, named: Named) void {
    const story = checking.story;
    check_item(checking, line, named.value);
    if (story.find_variable(named.name)) |variable| {
        const kind = story.linked.variable_kinds[variable];
        if (!fits(named.value, kind)) {
            checking.report(line, "'{s}' holds {s}, not {s}", .{
                named.name,
                noun_of_kind(kind),
                noun_of_value(named.value),
            });
        }
        return;
    }
    if (kreate.reads.find_history(story, named.name) != null) return;
    checking.report(line, "'{s}' names no variable or history", .{named.name});
}

/// The path names a text template, and each slot is one of its struct's, given once, with a
/// value of its type (§3.6.11).
fn check_render(checking: *Checking, line: u32, render: krtest_read.Render) void {
    const slots = checking.story.texts().slots_at(render.path) orelse {
        return checking.report(line, "'{s}' names no text template", .{render.path});
    };
    for (render.slots, 0..) |given, place| {
        for (render.slots[0..place]) |before| {
            if (!std.mem.eql(u8, before.name, given.name)) continue;
            checking.report(line, "the slot '{s}' is given twice", .{given.name});
        }
        const slot = slots.find(given.name) orelse {
            checking.report(line, "the template '{s}' has no slot '{s}'", .{
                render.path,
                given.name,
            });
            continue;
        };
        if (slots.tag_of(slot) == .any) {
            check_item_slot(checking, line, &slots, slot, given);
            continue;
        }
        const kind: Kind = switch (slots.tag_of(slot)) {
            .bool => .truth,
            .int => .whole,
            .float => .decimal,
            .bytes => .text,
            .any, .slice, .map, .named => unreachable,
        };
        if (fits(given.value, kind)) continue;
        checking.report(line, "'{s}' takes {s}, not {s}", .{
            given.name,
            noun_of_kind(kind),
            noun_of_value(given.value),
        });
    }
}

/// An item slot takes one item of its enum.
fn check_item_slot(
    checking: *Checking,
    line: u32,
    slots: *const compiler.text_template.Slots,
    slot: u32,
    given: Named,
) void {
    const enum_name = slots.member(slot).marker.name;
    if (given.value != .item) {
        checking.report(line, "'{s}' takes an item of {s}, not {s}", .{
            given.name,
            enum_name,
            noun_of_value(given.value),
        });
        return;
    }
    // The link found the slot's enum and its keyed map.
    const enum_declaration = slots.map_of(slot).?.enum_declaration;
    const other = item_outside_enum(checking.story, &given.value, enum_declaration) orelse return;
    checking.report(line, "'{s}' takes an item of {s}, not '.{s}'", .{
        given.name,
        enum_name,
        other,
    });
}

/// A set's value names items of the story.
fn check_item(checking: *Checking, line: u32, value: Value) void {
    for (value.named_items()) |name| {
        if (checking.story.find_item(name) != null) continue;
        checking.report(line, "'.{s}' is no item of the story", .{name});
    }
}

/// Whether a value of the test fits a variable or setting of `kind`: a whole number fits a
/// decimal one, an item a set, and any value a kind the link didn't settle.
fn fits(value: Value, kind: Kind) bool {
    return switch (value) {
        .whole => kind == .whole or kind == .decimal or kind == .unknown,
        .decimal => kind == .decimal or kind == .unknown,
        .truth => kind == .truth or kind == .unknown,
        .text => kind == .text or kind == .plural or kind == .unknown,
        .item, .items => kind == .set or kind == .unknown,
    };
}

fn noun_of_kind(kind: Kind) []const u8 {
    return switch (kind) {
        .unknown, .data => "a value",
        .whole => "a whole number",
        .decimal => "a decimal number",
        .truth => "a truth value",
        .text, .plural => "a text",
        .set => "items",
    };
}

fn noun_of_value(value: Value) []const u8 {
    return switch (value) {
        .whole => "a whole number",
        .decimal => "a decimal number",
        .truth => "a truth value",
        .text => "a text",
        .item => "an item",
        .items => "items",
    };
}
