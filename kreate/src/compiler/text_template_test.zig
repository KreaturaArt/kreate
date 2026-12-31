//! Text templates (spec §3.6.11): each form that one may hold, and each fault at its place in
//! the data file, through the whole link.

const std = @import("std");
const testing = std.testing;
const story_files = @import("story_files.zig");
const story_testing = @import("story_testing.zig");
const text_template = @import("text_template.zig");
const Linked = @import("story_linked.zig").Linked;
const line_testing = @import("line_testing.zig");
const limits = @import("core").limits;

const Entry = story_files.Entry;

const schema =
    \\/// kreate: enum CardKind
    \\$ = {:}Card
    \\
    \\struct Card {
    \\    /// kreate: text
    \\    name: bytes,
    \\    /// kreate: plural
    \\    plural: ?[]bytes,
    \\    power: int,
    \\    /// kreate: template CardText
    \\    rules: ?bytes,
    \\    /// kreate: template CardText 12
    \\    short: ?bytes,
    \\
    \\    struct CardText {
    \\        damage: int,
    \\        weight: ?float,
    \\        burns: bool,
    \\        player: ?bytes,
    \\        /// kreate: item CardKind
    \\        summons: any,
    \\        /// kreate: item Tool
    \\        with_tool: any,
    \\    }
    \\}
;

const owl = "{ \"owl\": .{ .name = \"Owl\", .plural = [\"owl\", \"owls\"], .power = 1, ";

const table_schema =
    \\$ = {:}Forms
    \\struct Forms {
    \\    dative: ?bytes,
    \\    count: int,
    \\    /// kreate: text
    \\    title: bytes,
    \\}
    \\
;

/// A story whose card has `field`, such as `.rules = "…"`.
fn entries_with(comptime field: []const u8) [12]Entry {
    return .{
        .{ .path = "cards.ziggy", .bytes = owl ++ "\n" ++ field ++ " } }\n" },
        .{ .path = "cards.ziggy-schema", .bytes = schema },
        .{ .path = "forms/short.ziggy", .bytes = "{ \"cat\": .{ .count = 1, .title = \"\" } }\n" },
        .{ .path = "forms/short.ziggy-schema", .bytes = table_schema },
        .{ .path = "forms/whole.ziggy", .bytes = "{\n" ++
            "\"cat\": .{ .count = 1, .title = \"\" },\n" ++
            "\"owl\": .{ .dative = \"der Eule\", .count = 1, .title = \"\" },\n}\n" },
        .{ .path = "forms/whole.ziggy-schema", .bytes = table_schema },
        .{ .path = "mood.krt", .bytes = "enum Mood: .loud, .soft\n" },
        .{ .path = "story.krt", .bytes = "" },
        .{ .path = "tools.ziggy", .bytes = "{ \"saw\": 1 }\n" },
        .{ .path = "tools.ziggy-schema", .bytes = "/// kreate: enum Tool\n$ = {:}int\n" },
        .{ .path = "tray.ziggy", .bytes = ".{ .dative = \"dem Tablett\" }\n" },
        .{ .path = "tray.ziggy-schema", .bytes = "$ = Tray\nstruct Tray { dative: bytes }\n" },
    };
}

fn expect_fault(comptime field: []const u8, expected: []const u8) !void {
    try story_testing.expect_diagnostics(&entries_with(field), expected);
}

/// Of a card whose rules text is `text`, as Ziggy writes it.
fn expect_rules_fault(comptime text: []const u8, expected: []const u8) !void {
    return expect_fault(".rules = \"" ++ text ++ "\"", expected);
}

test "§3.6.11: every form a text template may hold" {
    try expect_rules_fault("Deal {damage} damage, {weight} by {player}: {burns}.", "");
    try expect_rules_fault("Summon {summons.name}.\\nTwo lines.", "");
    try expect_rules_fault("{damage} {@plural(damage): hit / hits}", "");
    try expect_rules_fault("{damage} {@plural_of(damage, summons.plural)}", "");
    const dative = "@field(forms.whole, summons, \\\"dative\\\")";
    try expect_rules_fault("Feed {" ++ dative ++ "}{if burns: {" ++ dative ++ "}}.", "");
    try expect_rules_fault("{if burns: Burn. / Freeze.}{if not burns: Cold.}", "");
    try expect_rules_fault("{@em: Now} {@style(.loud): or {@em: never}}.", "");
    try expect_rules_fault("{if burns: {@plural(damage): {@em: one} / {damage}}}", "");
    try expect_rules_fault("A brace \\\\{, \\\\}, a slash / \\\\/ and \\\\\\\\.", "");
    try expect_rules_fault("", "");
    try expect_fault(".rules = \n\\\\Deal {damage}.\n\\\\\n\\\\Then rest.\n", "");
}

const forms = " a text template holds only '{slot}', '{slot.field}', and the forms 'if', " ++
    "'@plural', '@plural_of', '@field', '@em' and '@style'\n";

test "§13.2.7: a form that no text template holds" {
    try expect_rules_fault("{damage + 1}", "cards.ziggy:2:19:" ++ forms);
    try expect_rules_fault("{1}", "cards.ziggy:2:12:" ++ forms);
    try expect_rules_fault("{@once: a}", "cards.ziggy:2:12:" ++ forms);
    try expect_rules_fault("{@pause(1)}", "cards.ziggy:2:12:" ++ forms);
    try expect_rules_fault("{@min(damage, 1)}", "cards.ziggy:2:12:" ++ forms);
    try expect_rules_fault("{@plural(damage)}", "cards.ziggy:2:12:" ++ forms);
    try expect_rules_fault("{@plural(1): a / b}", "cards.ziggy:2:20:" ++ forms);
    try expect_rules_fault("{@em(damage): a}", "cards.ziggy:2:15:" ++ forms);
    try expect_rules_fault("{@style(loud): a}", "cards.ziggy:2:19:" ++ forms);
    try expect_rules_fault("{if burns and burns: a}", "cards.ziggy:2:21:" ++ forms);
    try expect_rules_fault("{summons.name.x}", "cards.ziggy:2:24:" ++ forms);
    try expect_rules_fault("{@plural_of(damage, summons)}", "cards.ziggy:2:38:" ++ forms);
    try expect_rules_fault("{@field(cards, summons)}", "cards.ziggy:2:33:" ++ forms);
    try expect_rules_fault("{@field(cards, summons, .name)}", "cards.ziggy:2:35:" ++ forms);
    try expect_rules_fault("{@field(cards, .owl, power)}", "cards.ziggy:2:26:" ++ forms);
}

test "§13.2.7: a grammar table that isn't one, or lacks what a template reads" {
    try expect_rules_fault("{@field(form.whole, summons, 1)}",
        \\cards.ziggy:2:19: 'form.whole' names nothing
        \\
    );
    try expect_rules_fault("{@field(forms, summons, 1)}",
        \\cards.ziggy:2:19: 'forms' is no data file
        \\
    );
    try expect_rules_fault("{@field(tools, summons, 1)}",
        \\cards.ziggy:2:19: 'tools' isn't a map of structs
        \\
    );
    try expect_rules_fault("{@field(tray, summons, 1)}",
        \\cards.ziggy:2:19: 'tray' isn't a map of structs
        \\
    );
    try expect_rules_fault("{@field(forms.whole, damage, 1)}",
        \\cards.ziggy:2:32: '@field' looks up the item of an item slot, and 'damage' isn't one
        \\
    );
    try expect_rules_fault("{@field(forms.whole, summons, \\\"case\\\")}",
        \\cards.ziggy:2:43: 'case' is not a field of 'Forms'
        \\
    );
    try expect_rules_fault("{@field(forms.whole, summons, \\\"count\\\")}",
        \\cards.ziggy:2:43: 'count' isn't an unmarked 'bytes', which '@field' prints
        \\
    );
    try expect_rules_fault("{@field(forms.whole, summons, \\\"title\\\")}",
        \\cards.ziggy:2:43: 'title' isn't an unmarked 'bytes', which '@field' prints
        \\
    );
    try expect_rules_fault("{burns}{@field(forms.short, summons, \\\"dative\\\")}",
        \\cards.ziggy:2:19: 'short' has no entry for the item 'owl' of 'CardKind'
        \\
    );
}

test "§13.2.7: a slot, a step or a style that isn't there or doesn't fit" {
    try expect_rules_fault("{power}",
        \\cards.ziggy:2:12: 'power' is no slot of 'CardText'
        \\
    );
    try expect_rules_fault("A {summons}.",
        \\cards.ziggy:2:14: 'summons' is an item: print a field of its entry, as in '{summons.name}'
        \\
    );
    try expect_rules_fault("{damage.name}",
        \\cards.ziggy:2:12: 'damage' is no item, so it has no 'name'
        \\
    );
    try expect_rules_fault("{summons.nam}",
        \\cards.ziggy:2:19: 'nam' is not a field of 'Card'
        \\
    );
    try expect_rules_fault("{summons.power}",
        \\cards.ziggy:2:19: 'power' isn't marked 'kreate: text'
        \\
    );
    try expect_rules_fault("{@plural_of(damage, summons.name)}",
        \\cards.ziggy:2:38: 'name' isn't marked 'kreate: plural'
        \\
    );
    try expect_rules_fault("{with_tool.name}",
        \\cards.ziggy:2:12: an item of 'Tool' has no fields
        \\
    );
    try expect_rules_fault("{@plural(weight): a / b}",
        \\cards.ziggy:2:20: '@plural' counts an int slot, and 'weight' isn't one
        \\
    );
    try expect_rules_fault("{if damage: a}",
        \\cards.ziggy:2:15: 'if' asks a bool slot, and 'damage' isn't one
        \\
    );
    try expect_rules_fault("{@style(.lound): a}",
        \\cards.ziggy:2:19: '.lound' names no item
        \\
    );
}

test "§13.2.7: choices, glue, a control character and a scan's error" {
    try expect_rules_fault("{if burns: a / b / c}",
        \\cards.ziggy:2:12: 'if' has one text or two, not 3: '\/' is a slash
        \\
    );
    try expect_rules_fault("{@plural(damage): a}",
        \\cards.ziggy:2:12: '@plural' has 1 form, and the language has 2
        \\
    );
    try expect_rules_fault("{@em: a / b}",
        \\cards.ziggy:2:12: a marked text is one, not 2: '\/' is a slash
        \\
    );
    try expect_rules_fault("a\\\\",
        \\cards.ziggy:2:12: a text template has no glue: write '\\' for a backslash
        \\
    );
    try expect_rules_fault("a\\tb",
        \\cards.ziggy:2:12: a tab or another control character in a text template
        \\
    );
    try expect_rules_fault("a\\n{damage",
        \\cards.ziggy:2:14: inline logic isn't closed with '}' on its line
        \\
    );
    try expect_fault(".rules =\n  \\\\Deal {damage}.\n  \\\\Or {harm}.\n",
        \\cards.ziggy:4:9: 'harm' is no slot of 'CardText'
        \\
    );
}

test "§3.6.11: a template's LIMIT holds with each value at its longest" {
    // 4 for a number, 5 for a truth value, nothing for the host's text.
    try expect_fault(".short = \"{damage} {weight} {player}ab\"", "");
    try expect_fault(".short = \"{burns} {summons.name}\\nab\"", "");
    try expect_fault(".short = \"{@em: äöü} {@plural(damage): one / {damage} two}\"", "");
    const dative = "{@field(forms.whole, summons, \\\"dative\\\")}";
    try expect_fault(".short = \"An " ++ dative ++ ".\"", "");
    try expect_fault(".short = \"Mit " ++ dative ++ ".\"",
        \\cards.ziggy:2:11: 13 code points at its longest, the limit is 12
        \\
    );
    try expect_fault(".short = \"{damage} {weight} {player}abc\"",
        \\cards.ziggy:2:11: 13 code points at its longest, the limit is 12
        \\
    );
    try expect_fault(".short = \"{if burns: 12345678 / 1} {@plural_of(damage, summons.plural)}\"",
        \\cards.ziggy:2:11: 13 code points at its longest, the limit is 12
        \\
    );
}

var fuzz_story: ?*const Linked = null;

/// The slots of the test's card, in a story linked once for every input.
fn fuzz_slots() !text_template.Slots {
    if (fuzz_story == null) {
        const allocator = std.heap.page_allocator;
        fuzz_story = try line_testing.link(allocator, &entries_with(".rules = \"\""));
    }
    const linked = fuzz_story.?;
    for (linked.documents.reads, 0..) |*read, index| {
        for (read.*.?.schema.declarations, 0..) |declaration, slots| {
            if (declaration.holds_slots) return .{
                .tree = &linked.tree,
                .documents = &linked.documents,
                .data_file = @intCast(index),
                .declaration = @intCast(slots),
            };
        }
    }
    unreachable;
}

/// Any text of a document is a template, or has a fault inside it: the same one twice.
fn check_any(_: void, smith: *testing.Smith) anyerror!void {
    var input: [limits.text_value_bytes_max]u8 = undefined;
    const text = input[0..smith.slice(&input)];
    if (!std.unicode.utf8ValidateSlice(text)) return;
    const slots = try fuzz_slots();
    var faults: [2]text_template.Fault = .{ .{}, .{} };
    var are_valid: [2]bool = undefined;
    for (&faults, &are_valid) |*fault, *is_valid| {
        const rules: text_template.Rules = .{ .language = .english, .limit = 12 };
        const result = text_template.check(&slots, &rules, text, fault);
        is_valid.* = if (result) true else |_| false;
        if (!is_valid.*) try testing.expect(fault.offset <= text.len);
    }
    try testing.expectEqual(are_valid[0], are_valid[1]);
    try testing.expectEqualStrings(faults[0].message(), faults[1].message());
}

test "fuzz: any text is a text template, or has a fault inside it" {
    try testing.fuzz({}, check_any, .{ .corpus = &.{
        "Deal {damage} damage, {weight} by {player}.",
        "{@plural_of(damage, summons.plural)}\n{if not burns: {@em: a} / b}",
        "{@field(forms.whole, summons, \"dative\")}{@field(forms.short, summons, \"dative\")}",
        "{@style(.loud): {@plural(damage): one / two}} \\{",
        "",
    } });
}
