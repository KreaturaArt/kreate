//! The text templates of a linked story's data, rendered with the slots the host gives (spec
//! §3.6.11, §11.1.11), with no story running: a card's rules text in a menu, a test or a
//! server. A render reads the linked story's bytes, writes into what the caller holds, and
//! changes nothing else, so it may come at any time, during a step too.
//!
//! With a language pack (§10.5), a template that has a translation prints it, with the numbers
//! and plural forms of its language, and the item texts that the pack has. As for a line, the
//! source's text is worked out first: an error of it is one in every language, and it is what
//! a translation that meets one falls back on.
//!
//! No compiled form of a template is kept: its text is scanned as the link's check scans it
//! (text_template.zig), and each line is put together as a printed line is (composed.zig). So
//! a text that no check has seen gives an error, never a crash.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = core.limits;
const runtime = @import("runtime");
const compiler = @import("compiler");
const kreate_data = @import("kreate_data");
const composed_module = @import("composed.zig");
const reads = @import("reads.zig");

const operators = runtime.operators;
const text_template = compiler.text_template;
const story_paths = compiler.story_paths;
const Composed = composed_module.Composed;
const Document = kreate_data.document.Document;
const Documents = compiler.story_documents.Documents;
const Language = core.Language;
const Layout = composed_module.Layout;
const Line = text_template.Line;
const Linked = compiler.story_linked.Linked;
const Pack = compiler.pack_image.Pack;
const Read = compiler.story_data.Read;
const Span = composed_module.Span;
const StartingEnv = compiler.story_starting.Env;
const Translation = compiler.replaced_texts.Translation;
const no_node = kreate_data.document.none;

/// What a render may meet (§13.3.11). It then gives no text.
pub const Error = error{
    /// The path names no text template, or a `null` one.
    NoTextTemplate,
    /// The template's struct has no such slot: `Rendered.slot` is its name.
    UnknownSlot,
    /// A value of another type than its slot's, an item that isn't one of the slot's enum, or
    /// a text that isn't UTF-8.
    SlotMismatch,
    /// A slot that prints, or the field of its item that does, is null.
    SlotNull,
    /// The text breaks a rule of §3.6.11: the link checks a data file's, so one from
    /// somewhere else.
    TemplateInvalid,
} || composed_module.Error;

/// A slot's value, by name.
pub const Slot = struct {
    name: []const u8,
    value: Value,

    pub const Value = union(enum) {
        null,
        truth: bool,
        /// For a slot `int`, and one `float`.
        whole: i32,
        decimal: f32,
        text: []const u8,
        /// An item of the slot's enum, by its name.
        item: []const u8,
    };
};

/// A rendered text, in memory of the caller's.
pub const Rendered = struct {
    text_buffer: [limits.text_value_bytes_max]u8 = undefined,
    text_count: u32 = 0,
    spans_buffer: [composed_module.line_marks_max]Span = undefined,
    spans_count: u32 = 0,
    /// The slot that an error is about, or empty: the host's own name of it, or the schema's.
    slot: []const u8 = "",

    /// The text, a `\n` between its lines.
    pub fn text(rendered: *const Rendered) []const u8 {
        return rendered.text_buffer[0..rendered.text_count];
    }

    /// Its emphasis and styles, in the order they start (§9.1.4). A style's name is the
    /// linked story's.
    pub fn spans(rendered: *const Rendered) []const Span {
        return rendered.spans_buffer[0..rendered.spans_count];
    }

    fn add_break(rendered: *Rendered) Error!void {
        if (rendered.text_count == rendered.text_buffer.len) return error.TextTooLong;
        rendered.text_buffer[rendered.text_count] = '\n';
        rendered.text_count += 1;
    }

    fn add_line(rendered: *Rendered, line: *const Composed) Error!void {
        const start = rendered.text_count;
        if (line.text_count > rendered.text_buffer.len - start) return error.TextTooLong;
        if (line.spans_count > rendered.spans_buffer.len - rendered.spans_count) {
            return error.OutputFull;
        }
        @memcpy(rendered.text_buffer[start..][0..line.text_count], line.text[0..line.text_count]);
        rendered.text_count += line.text_count;
        for (line.spans[0..line.spans_count]) |span| {
            rendered.spans_buffer[rendered.spans_count] = .{
                .start = start + span.start,
                .end = start + span.end,
                .style = span.style,
            };
            rendered.spans_count += 1;
        }
    }
};

pub const Texts = struct {
    linked: *const Linked,
    /// A story's own texts read its data files as the host replaced them (§3.6.9).
    starting: ?*const StartingEnv = null,
    /// The language they print in. Those of a story print in its own until they get one.
    language: union(enum) { of_story, pack: ?*const Pack } = .{ .pack = null },

    /// The texts of `linked`, which stays as long as they do.
    pub fn init(linked: *const Linked) Texts {
        return .{ .linked = linked };
    }

    /// Prints in the language of `pack` from now on, or in the source's for null, at any time:
    /// it is these texts' alone, and no story's. They read the pack, and the memory it was
    /// loaded into, until they get another.
    pub fn set_language(
        texts: *Texts,
        pack: ?*const Pack,
    ) error{PackOfAnotherStory}!void {
        if (pack) |own| {
            const hash = compiler.linked_image.hash_of(texts.linked);
            if (own.parts.story[0] != hash) return error.PackOfAnotherStory;
        }
        texts.language = .{ .pack = pack };
    }

    /// The pack they read now, if any.
    fn pack_now(texts: *const Texts) ?*const Pack {
        return switch (texts.language) {
            .of_story => texts.starting.?.pack,
            .pack => |pack| pack,
        };
    }

    /// Renders the text template at `path`, such as `cards.owl.rules`, into `rendered`. A slot
    /// that isn't given is null, and the last of one given twice counts.
    pub fn render(
        texts: *const Texts,
        path: []const u8,
        given: []const Slot,
        rendered: *Rendered,
    ) Error!void {
        rendered.* = .{};
        const at = texts.find(path) orelse return error.NoTextTemplate;
        return texts.render_at(at, given, rendered);
    }

    /// The same of the template `field` of the entry `key` of the data file `data_file`, or of
    /// the map that its root's field `map` holds, if it isn't "".
    pub fn render_entry(
        texts: *const Texts,
        data_file: u32,
        map: []const u8,
        key: []const u8,
        field: []const u8,
        given: []const Slot,
        rendered: *Rendered,
    ) Error!void {
        rendered.* = .{};
        const root: At = .{ .data_file = data_file, .node = Document.root };
        const top = if (map.len == 0) root else texts.step(root, map) orelse
            return error.NoTextTemplate;
        const entry = texts.step(top, key) orelse return error.NoTextTemplate;
        const at = texts.step(entry, field) orelse return error.NoTextTemplate;
        return texts.render_at(at, given, rendered);
    }

    fn render_at(
        texts: *const Texts,
        at: At,
        given: []const Slot,
        rendered: *Rendered,
    ) Error!void {
        const slots = texts.slots_of(at) orelse return error.NoTextTemplate;
        var buffer: [limits.text_value_bytes_max]u8 = undefined;
        const document = &texts.read_of(at.data_file).document;
        const text = text_template.text_at(document, at.node, &buffer) orelse
            return error.NoTextTemplate;
        var renderer: Renderer = .{
            .texts = texts,
            .slots = .{
                .tree = &texts.linked.tree,
                .documents = texts.documents(),
                .data_file = at.data_file,
                .declaration = slots,
            },
            .given = given,
            .language = texts.linked.source_language(),
            .rendered = rendered,
        };
        try renderer.run(text);
        const found = texts.translation_of(at) orelse return;
        renderer.language = found.language;
        renderer.is_translated = true;
        renderer.run(found.form(0)) catch {
            renderer.language = texts.linked.source_language();
            renderer.is_translated = false;
            try renderer.run(text);
        };
    }

    /// The translation of the marked text at `at`, or null.
    fn translation_of(texts: *const Texts, at: At) ?Translation {
        const pack = texts.pack_now() orelse return null;
        return compiler.replaced_texts.translation_of(pack, &.{
            .linked = texts.linked,
            .data_file = at.data_file,
            .read = texts.read_of(at.data_file),
            .node = at.node,
            .data_packs = if (texts.starting) |own| own.data_packs_of(at.data_file) else &.{},
        });
    }

    /// The slots of the text template at `path`, or null if none is there.
    pub fn slots_at(texts: *const Texts, path: []const u8) ?text_template.Slots {
        const at = texts.find(path) orelse return null;
        return .{
            .tree = &texts.linked.tree,
            .documents = texts.documents(),
            .data_file = at.data_file,
            .declaration = texts.slots_of(at) orelse return null,
        };
    }

    fn documents(texts: *const Texts) *const Documents {
        return if (texts.starting) |starting| &starting.documents else &texts.linked.documents;
    }

    fn read_of(texts: *const Texts, data_file: u32) *const Read {
        // A linked story's data files all read.
        return &texts.documents().reads[data_file].?;
    }

    /// The same, for a text that prints translated: the language's own file, but for one that
    /// the host replaced (§10.1.7).
    fn translated_read_of(texts: *const Texts, data_file: u32) *const Read {
        const own = texts.read_of(data_file);
        const pack = texts.pack_now() orelse return own;
        const shipped = &texts.linked.documents.reads[data_file].?;
        if (own.document.nodes.ptr != shipped.document.nodes.ptr) return own;
        return if (pack.data[data_file]) |*overlay| overlay else own;
    }

    const At = struct { data_file: u32, node: u32 };

    /// The value at `path` in a data file.
    fn find(texts: *const Texts, path: []const u8) ?At {
        var names = std.mem.splitScalar(u8, path, '.');
        const target = reads.find_first(&texts.linked.tree, &names) orelse return null;
        if (target.kind != .data_file) return null;
        var at: At = .{ .data_file = target.index, .node = Document.root };
        // A path has a step per name, so as many as it is long, at most.
        while (names.next()) |name| at = texts.step(at, name) orelse return null;
        return at;
    }

    /// The struct of the slots of the text template at `at`, in its file's schema, if one is.
    fn slots_of(texts: *const Texts, at: At) ?u32 {
        const read = texts.read_of(at.data_file);
        for (read.found.list()) |found| {
            if (found.kind != .template or found.node != at.node) continue;
            return read.schema.members[found.member].marker.slots;
        }
        return null;
    }

    /// From the value at `at` to its field or entry `name`, or from an item to its entry's.
    fn step(texts: *const Texts, at: At, name: []const u8) ?At {
        const from = texts.entry_of(at) orelse at;
        const document = &texts.read_of(from.data_file).document;
        const node = switch (document.node(from.node).tag) {
            .@"struct" => story_paths.field_value(document, from.node, name),
            .map => story_paths.entry_value(document, from.node, name),
            else => no_node,
        };
        return if (node == no_node) null else .{ .data_file = from.data_file, .node = node };
    }

    /// The entry of the item that stands at `at`, in its enum's keyed map (§3.6.6).
    fn entry_of(texts: *const Texts, at: At) ?At {
        const read = texts.read_of(at.data_file);
        if (read.document.node(at.node).tag != .@"enum") return null;
        for (read.found.list()) |found| {
            if (found.kind != .used or found.node != at.node) continue;
            const tree = &texts.linked.tree;
            const map = texts.documents().map_named(tree, found.enum_name) orelse return null;
            const map_read = texts.read_of(map.data_file);
            const name = found.spelled(&read.document);
            const node = Documents.entry_in(map_read, tree, map, name) orelse return null;
            return .{ .data_file = map.data_file, .node = node };
        }
        return null;
    }
};

const Renderer = struct {
    texts: *const Texts,
    slots: text_template.Slots,
    given: []const Slot,
    /// The text's own, and whether its items' texts are translated too.
    language: Language,
    is_translated: bool = false,
    rendered: *Rendered,

    fn run(renderer: *Renderer, text: []const u8) Error!void {
        const rendered = renderer.rendered;
        rendered.text_count = 0;
        rendered.spans_count = 0;
        rendered.slot = "";
        errdefer {
            rendered.text_count = 0;
            rendered.spans_count = 0;
        }
        try renderer.check_given();
        try renderer.add_text(text);
        assert(rendered.slot.len == 0);
    }

    /// Each slot given is one of the struct's, and its value of the slot's type, or null.
    fn check_given(renderer: *Renderer) Error!void {
        for (renderer.given) |given| {
            const slot = renderer.slots.find(given.name) orelse {
                renderer.rendered.slot = given.name;
                return error.UnknownSlot;
            };
            if (renderer.fits(slot, given.value)) continue;
            renderer.rendered.slot = given.name;
            return error.SlotMismatch;
        }
    }

    fn fits(renderer: *const Renderer, slot: u32, value: Slot.Value) bool {
        const tag = renderer.slots.tag_of(slot);
        return switch (value) {
            .null => true,
            .truth => tag == .bool,
            .whole => tag == .int or tag == .float,
            .decimal => |decimal| tag == .float and std.math.isFinite(decimal),
            .text => |text| tag == .bytes and std.unicode.utf8ValidateSlice(text),
            .item => |name| tag == .any and renderer.entry_of(slot, name) != null,
        };
    }

    /// The entry of the item `name` of the item slot's enum.
    fn entry_of(renderer: *const Renderer, slot: u32, name: []const u8) ?u32 {
        const map = renderer.slots.map_of(slot) orelse return null;
        const map_read = renderer.texts.read_of(map.data_file);
        return Documents.entry_in(map_read, renderer.slots.tree, map, name);
    }

    /// The slot's value, which isn't null: the last that is given.
    fn value_of(renderer: *Renderer, slot: u32) Error!Slot.Value {
        const name = renderer.slots.schema().member_name(slot);
        var index = renderer.given.len;
        while (index > 0) {
            index -= 1;
            const given = renderer.given[index];
            if (!std.mem.eql(u8, given.name, name)) continue;
            if (given.value != .null) return given.value;
            break;
        }
        renderer.rendered.slot = name;
        return error.SlotNull;
    }

    /// The template's lines. One whose forms print nothing goes, with its break, as a printed
    /// line does (§9.1.3); one that is written empty stays.
    fn add_text(renderer: *Renderer, text: []const u8) Error!void {
        var lines: text_template.Lines = .{ .text = text };
        var line: Line = undefined;
        var added: u32 = 0;
        while (lines.next()) |span| {
            // Whoever wrote the text was told where it breaks a rule.
            var fault: text_template.Fault = .{};
            try line.scan(text, span, &fault);
            var composed: Composed = .{};
            try renderer.compose(&line, &composed);
            const has_forms = line.pieces.len > 1;
            if (composed.text_count == 0 and has_forms) continue;
            if (added > 0) try renderer.rendered.add_break();
            try renderer.rendered.add_line(&composed);
            added += 1;
        }
    }

    fn compose(renderer: *Renderer, line: *const Line, composed: *Composed) Error!void {
        var layout: Layout = .{ .composed = composed };
        for (line.pieces, 0..) |piece, position| {
            switch (piece.tag) {
                .text => if (layout.printing()) {
                    var buffer: [limits.line_token_bytes_max]u8 = undefined;
                    const in_form = layout.forms_count > 0;
                    try layout.write(line.words(position, in_form, &buffer));
                },
                .expression_head, .form_head => {
                    if (!layout.printing()) {
                        layout.begin_silent();
                        continue;
                    }
                    var fault: text_template.Fault = .{};
                    const head = try text_template.read_head(&renderer.slots, line, piece, &fault);
                    try renderer.begin(&layout, head);
                },
                .choice_separator => layout.next_choice(),
                .close => layout.close(),
                // The scan gives none (`Line.scan`).
                .glue => unreachable,
            }
        }
        assert(layout.forms_count == 0);
        composed.normalize();
    }

    /// A form's head: what it prints by itself, or which of its choices does.
    fn begin(renderer: *Renderer, layout: *Layout, head: text_template.Head) Error!void {
        switch (head) {
            .value => |slot| {
                const start = layout.composed.text_count;
                try renderer.write_value(layout, try renderer.value_of(slot));
                layout.begin_value(start);
            },
            .step => |step| try renderer.add_field(layout, step, null),
            .plural_of => |found| {
                const number = try renderer.value_of(found.number);
                try renderer.add_field(layout, found.step, number.whole);
            },
            .cell => |cell| try renderer.add_cell(layout, cell),
            .condition => |condition| {
                const value = try renderer.value_of(condition.slot);
                layout.begin_choices(if (value.truth != condition.negated) 0 else 1);
            },
            .plural => |slot| {
                const number = try renderer.value_of(slot);
                layout.begin_choices(form_index(renderer.language, number.whole));
            },
            .emphasis => try layout.begin_span(""),
            .style => |name| try layout.begin_span(name),
        }
    }

    fn write_value(renderer: *const Renderer, layout: *Layout, value: Slot.Value) Error!void {
        var buffer: [operators.number_bytes_max]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);
        const format: operators.Format = .of(renderer.language);
        switch (value) {
            .truth => |truth| try layout.write(if (truth) "true" else "false"),
            // A number fits its buffer.
            .whole => |whole| writer.print("{d}", .{whole}) catch unreachable,
            .decimal => |decimal| try operators.write_decimal(format, &writer, decimal),
            .text => |text| try layout.write(text),
            // The slot's type is another (`fits`), and `value_of` gives no null.
            .null, .item => unreachable,
        }
        try layout.write(writer.buffered());
    }

    /// The marked text that `step` leads to; of a plural one, the form for `number`.
    fn add_field(
        renderer: *Renderer,
        layout: *Layout,
        step: text_template.Step,
        number: ?i32,
    ) Error!void {
        const start = layout.composed.text_count;
        const item = (try renderer.value_of(step.slot)).item;
        const read = renderer.texts.read_of(step.map.data_file);
        const document = &read.document;
        // `check_given` found the entry.
        const entry = renderer.entry_of(step.slot, item).?;
        const name = read.schema.member_name(step.member);
        const field = story_paths.field_value(document, entry, name);
        const is_null = field == no_node or document.node(field).tag == .null;
        if (is_null) {
            renderer.rendered.slot = renderer.slots.schema().member_name(step.slot);
            return error.SlotNull;
        }
        if (try renderer.add_translation(layout, .{
            .data_file = step.map.data_file,
            .node = field,
        }, number)) return layout.begin_value(start);
        var buffer: [limits.text_value_bytes_max]u8 = undefined;
        const node = if (number) |count| renderer.form_node(document, field, count) else field;
        if (node != no_node) {
            try layout.write(text_template.text_at(document, node, &buffer) orelse "");
        }
        layout.begin_value(start);
    }

    /// The text that a grammar table has for the item.
    fn add_cell(renderer: *Renderer, layout: *Layout, cell: text_template.Cell) Error!void {
        const start = layout.composed.text_count;
        const item = (try renderer.value_of(cell.slot)).item;
        const texts = renderer.texts;
        const read = if (renderer.is_translated)
            texts.translated_read_of(cell.data_file)
        else
            texts.read_of(cell.data_file);
        const document = &read.document;
        const entry = story_paths.entry_value(document, Document.root, item);
        const name = read.schema.member_name(cell.member);
        const field = story_paths.field_value(document, entry, name);
        var buffer: [limits.text_value_bytes_max]u8 = undefined;
        const text = if (field == no_node)
            null
        else
            text_template.text_at(document, field, &buffer);
        try layout.write(text orelse {
            renderer.rendered.slot = renderer.slots.schema().member_name(cell.slot);
            return error.SlotNull;
        });
        layout.begin_value(start);
    }

    /// Writes the pack's text of the item's field at `at`, the form for `number` by the
    /// text's own language. False if it has none.
    fn add_translation(
        renderer: *Renderer,
        layout: *Layout,
        at: Texts.At,
        number: ?i32,
    ) Error!bool {
        if (!renderer.is_translated) return false;
        const found = renderer.texts.translation_of(at) orelse return false;
        const form = if (number) |count|
            form_index(found.language, count)
        else
            0;
        try layout.write(found.form(form));
        return true;
    }

    /// The form for `number` of the plural text at `field`; the last, for one it lacks
    /// (§3.6.7), or `no_node` if it has none.
    fn form_node(
        renderer: *const Renderer,
        document: *const Document,
        field: u32,
        number: i32,
    ) u32 {
        const source = renderer.texts.linked.source_language();
        const array = document.node(field);
        assert(array.tag == .array);
        if (array.child_count == 0) return no_node;
        const form = @min(form_index(source, number), array.child_count - 1);
        var node = array.first_child;
        for (0..form) |_| node = document.node(node).next_sibling;
        return node;
    }
};

fn form_index(language: Language, number: i32) u32 {
    // Only a value that is no number has no form.
    return operators.plural_form_index(language, .{ .whole = number }) catch unreachable;
}
