//! What the editor shows of a linked story (spec §12.5.2, §12.5.3): its actors, its answer lines
//! and the notes on it, each as an array of dictionaries, for the dock's script. `file` is the
//! project's path of a file, `level` the folder that a scene of the same name loads.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const compiler = @import("compiler");
const godot = @import("godot");
const kreate = @import("kreate");
const variants = @import("variants.zig");

const Array = godot.builtin.Array;
const Dictionary = godot.builtin.Dictionary;
const Linked = kreate.Linked;
const Path = kreate.places.Path;
const Variant = godot.builtin.Variant;
const Writer = std.Io.Writer;
const cue_table = kreate.cue_table;
const none = kreate.state.none;
const story_notes = compiler.story_notes;

/// The tones that one character uses, at most (spec §13.1).
const tones_max = 16;
/// The bytes of a note or a path, at most: a longer one is cut.
const text_bytes_max = Path.bytes_max + 256;

/// The linked story and the folder in the project that it is from, `res://story`.
pub const Facts = struct {
    linked: *const Linked,
    folder: []const u8,

    /// Every character and prop: `path`, `handle` (empty for a character that is offstage),
    /// `is_prop`, `tones` that its lines use, `level`, `file` and `line`.
    pub fn actors(facts: Facts, allocator: Allocator) Allocator.Error!Array {
        const tables = &facts.linked.tables;
        const tones = try allocator.alloc(Tones, tables.characters.len);
        defer allocator.free(tones);
        facts.collect_tones(tones);
        var list = variants.array_of_tag(.dictionary);
        for (tables.characters, tones) |character, *used| {
            var row = facts.row_of(character.declaration.to_int());
            defer row.deinit();
            const has_actor = character.actor != none;
            const handle = if (has_actor)
                facts.linked.tree.strings.get(tables.actors[character.actor].handle)
            else
                "";
            variants.put(&row, "handle", variants.variant_of_text(handle));
            variants.put(&row, "is_prop", .init(bool, false));
            variants.put(&row, "tones", tones_of(used));
            variants.append(&list, .init(Dictionary, row));
        }
        for (tables.actors) |actor| {
            if (actor.character != none) continue;
            var row = facts.row_of(actor.declaration.to_int());
            defer row.deinit();
            const handle = facts.linked.tree.strings.get(actor.handle);
            variants.put(&row, "handle", variants.variant_of_text(handle));
            variants.put(&row, "is_prop", .init(bool, true));
            variants.put(&row, "tones", tones_of(&.{}));
            variants.append(&list, .init(Dictionary, row));
        }
        return list;
    }

    const Tones = struct {
        names: [tones_max][]const u8 = undefined,
        count: u32 = 0,
    };

    fn collect_tones(facts: Facts, tones: []Tones) void {
        const linked = facts.linked;
        @memset(tones, .{});
        for (linked.tables.messages) |message| {
            const tone = linked.tree.strings.get(message.tone);
            if (message.speaker.is_none() or tone.len == 0) continue;
            const speaker = linked.targets[message.speaker.to_int()];
            if (speaker.kind != .character) continue;
            const used = &tones[speaker.index];
            for (used.names[0..used.count]) |name| {
                if (std.mem.eql(u8, name, tone)) break;
            } else {
                // The link has refused a character with more.
                assert(used.count < tones_max);
                used.names[used.count] = tone;
                used.count += 1;
            }
        }
    }

    fn tones_of(used: *const Tones) Variant {
        var list = variants.array_of_tag(.string);
        defer list.deinit();
        for (used.names[0..used.count]) |name| {
            variants.append(&list, variants.variant_of_text(name));
        }
        return .init(Array, list);
    }

    /// Every answer line: `event`, `actor` (its handle, empty where it names none), `path` of the
    /// actor's character or prop, `item` that it names (an enum's name for all of its items),
    /// `areas`, and `command`, which sends such an event to a console.
    pub fn answers(facts: Facts) Array {
        const table: cue_table.Table = .{ .linked = facts.linked };
        var list = variants.array_of_tag(.dictionary);
        for (0..table.answers_count()) |record| {
            const answer = table.answer(@intCast(record));
            var row = facts.row_of(answer.declaration);
            defer row.deinit();
            const key: Key = .of(facts.linked, &answer);
            variants.put(&row, "event", variants.variant_of_text(@tagName(answer.event)));
            var buffer: [text_bytes_max]u8 = undefined;
            const path = if (key.subject == none) "" else facts.path_of(key.subject, &buffer);
            variants.put(&row, "path", variants.variant_of_text(path));
            variants.put(&row, "actor", variants.variant_of_text(key.handle));
            const item = if (key.item == none) "" else facts.name_of(key.item);
            variants.put(&row, "item", variants.variant_of_text(item));
            variants.put(&row, "areas", facts.areas_of(table, &answer));
            variants.put(&row, "command", facts.command_of(answer.event, path, key.item));
            variants.append(&list, .init(Dictionary, row));
        }
        return list;
    }

    /// Whom and what an answer line is about, whether a key says so or the character it is in.
    const Key = struct {
        /// The declaration of a character or a prop, or `none`.
        subject: u32 = none,
        handle: []const u8 = "",
        /// The declaration of an item or an enum, or `none`.
        item: u32 = none,

        fn of(linked: *const Linked, answer: *const cue_table.Answer) Key {
            const tables = &linked.tables;
            var key: Key = .{};
            var character: u32 = none;
            const scope = linked.tree.declarations[answer.declaration].scope;
            if (scope != none) character = for (tables.characters, 0..) |*found, record| {
                if (found.declaration.to_int() == scope) break @intCast(record);
            } else unreachable;
            for ([_]?@TypeOf(answer.key.?){ answer.key, answer.key_item }) |maybe_target| {
                const target = maybe_target orelse continue;
                switch (target.kind) {
                    .item, .@"enum" => key.item = target.index,
                    .character => character = target.index,
                    .actor => {
                        key.subject = tables.actors[target.index].declaration.to_int();
                        key.handle = linked.tree.strings.get(tables.actors[target.index].handle);
                    },
                    // A line that links has keys of these kinds only.
                    else => unreachable,
                }
            }
            if (character == none) return key;
            const found = tables.characters[character];
            key.subject = found.declaration.to_int();
            if (found.actor != none) {
                key.handle = linked.tree.strings.get(tables.actors[found.actor].handle);
            }
            return key;
        }
    };

    fn areas_of(facts: Facts, table: cue_table.Table, answer: *const cue_table.Answer) Variant {
        var list = variants.array_of_tag(.string);
        defer list.deinit();
        const start = answer.areas.start;
        for (start..start + answer.areas.count) |reference| {
            const record = table.answer_area(@intCast(reference));
            if (record == none) continue;
            const declaration = facts.linked.tables.areas[record].declaration.to_int();
            var buffer: [text_bytes_max]u8 = undefined;
            const path = facts.path_of(declaration, &buffer);
            variants.append(&list, variants.variant_of_text(path));
        }
        return .init(Array, list);
    }

    /// `send use(fair.fenn, .herring)`: for a line that names no item, or an enum, with the first
    /// item that fits, for whoever plays it to change.
    fn command_of(
        facts: Facts,
        event: compiler.story_resolve.Event,
        path: []const u8,
        key_item: u32,
    ) Variant {
        var buffer: [2 * text_bytes_max]u8 = undefined;
        var command: Writer = .fixed(&buffer);
        command.print("send {t}({s}", .{ event, path }) catch unreachable;
        if (event == .use or event == .happen) {
            const item = facts.first_item(key_item);
            if (item == none) return variants.variant_of_text("");
            if (path.len > 0) command.writeAll(", ") catch unreachable;
            command.print(".{s}", .{facts.name_of(item)}) catch unreachable;
        }
        command.writeAll(")") catch unreachable;
        return variants.variant_of_text(command.buffered());
    }

    /// `key` itself, if it is an item, or the first of the enum `key`, or of the story for `none`.
    fn first_item(facts: Facts, key: u32) u32 {
        const declarations = facts.linked.tree.declarations;
        if (key != none and declarations[key].kind == .item) return key;
        for (declarations, 0..) |declaration, index| {
            if (declaration.kind != .item) continue;
            if (key == none or declaration.scope == key) return @intCast(index);
        }
        return none;
    }

    /// What `kreate check --notes` lists (spec §13.2): `kind`, `text`, `file` and `line`.
    // lint: allow recursion: it calls the compiler's.
    pub fn notes(facts: Facts, allocator: Allocator) Allocator.Error!Array {
        const linked = facts.linked;
        const marks = try allocator.alloc(u8, linked.tree.declarations.len);
        defer allocator.free(marks);
        const buffer = try allocator.alloc(
            story_notes.Note,
            story_notes.notes_count_max(linked),
        );
        defer allocator.free(buffer);
        var list = variants.array_of_tag(.dictionary);
        for (story_notes.collect(linked, marks, buffer)) |note| {
            var row: Dictionary = .init();
            defer row.deinit();
            var text_buffer: [text_bytes_max]u8 = undefined;
            var text: Writer = .fixed(&text_buffer);
            story_notes.write_note(linked, note, &text) catch {};
            variants.put(&row, "kind", variants.variant_of_text(@tagName(note.kind)));
            variants.put(&row, "text", variants.variant_of_text(text.buffered()));
            facts.put_place(&row, note.place.file, note.place.line);
            variants.append(&list, .init(Dictionary, row));
        }
        return list;
    }

    /// A row with the path and the place of `declaration`.
    fn row_of(facts: Facts, declaration: u32) Dictionary {
        const found = facts.linked.tree.declarations[declaration];
        var row: Dictionary = .init();
        if (found.kind != .answer) {
            var buffer: [text_bytes_max]u8 = undefined;
            const path = facts.path_of(declaration, &buffer);
            variants.put(&row, "path", variants.variant_of_text(path));
        }
        facts.put_place(&row, found.file, found.place.line);
        return row;
    }

    fn put_place(facts: Facts, row: *Dictionary, file: u32, line: u32) void {
        assert(line >= 1);
        const path = facts.linked.files[file].path;
        var buffer: [2 * variants.text_bytes_max]u8 = undefined;
        const whole = std.fmt.bufPrint(&buffer, "{s}/{s}", .{ facts.folder, path }) catch path;
        const slash = std.mem.indexOfScalar(u8, path, '/') orelse 0;
        variants.put(row, "file", variants.variant_of_text(whole));
        variants.put(row, "line", .init(i64, line));
        variants.put(row, "level", variants.variant_of_text(path[0..slash]));
    }

    fn name_of(facts: Facts, declaration: u32) []const u8 {
        const tree = &facts.linked.tree;
        return tree.strings.get(tree.declarations[declaration].name);
    }

    fn path_of(facts: Facts, declaration: u32, buffer: *[text_bytes_max]u8) []const u8 {
        var writer: Writer = .fixed(buffer);
        const path: Path = .of(&facts.linked.tree, declaration);
        path.write(&facts.linked.tree, &writer) catch unreachable;
        return writer.buffered();
    }
};
