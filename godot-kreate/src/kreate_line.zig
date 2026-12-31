//! A printed line as a game gets it (spec §12.4): what the signals `line` and `bark` hand over, and
//! an option's title. It keeps its own copy of everything, so a game may hold it as long as it
//! wants.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const godot = @import("godot");
const kreate = @import("kreate");
const actors = @import("actors.zig");
const members = @import("members.zig");
const objects = @import("objects.zig");
const variants = @import("variants.zig");

const Array = godot.builtin.Array;
const Dictionary = godot.builtin.Dictionary;
const Node = godot.class.Node;
const Object = godot.class.Object;
const Output = kreate.output.Output;
const PackedStringArray = godot.builtin.PackedStringArray;
const RefCounted = godot.class.RefCounted;
const Registry = godot.extension.Registry;
const String = godot.builtin.String;
const StringName = godot.builtin.StringName;
const Variant = godot.builtin.Variant;

pub const KreateLine = struct {
    base: *RefCounted,
    allocator: Allocator,
    /// The node that speaks, by its ID: it may be freed before a box shows the line.
    speaker_id: ?u64 = null,
    /// The speaker's path, `fair.fenn`; empty for narration.
    character: String,
    character_name: String,
    tone: StringName,
    text: String,
    line_id: String,
    take: String,
    language: String,
    tags: PackedStringArray,
    spans: Array,
    pauses: Array,
    glue: bool = false,

    pub fn register(registry: *Registry) void {
        const class = registry.createClass(KreateLine, registry.allocator, .{
            .name = "KreateLine",
        });
        inline for (.{
            "speaker",  "character", "character_name", "tone",   "text", "line_id", "take",
            "language", "tags",      "spans",          "pauses", "glue",
        }) |name| members.add_property(class, KreateLine, name, "");
    }

    pub fn unregister(registry: *Registry) void {
        registry.removeClass(KreateLine);
    }

    // lint: allow recursion: it calls the allocator's.
    pub fn create(allocator: *Allocator) !*KreateLine {
        const line = try allocator.create(KreateLine);
        line.* = .empty(.init(), allocator.*);
        line.base.setInstance(KreateLine, line);
        return line;
    }

    pub fn recreate(allocator: *Allocator, object: *Object) *KreateLine {
        const line = allocator.create(KreateLine) catch @panic("out of memory");
        line.* = .empty(@ptrCast(object), allocator.*);
        line.base.setInstance(KreateLine, line);
        return line;
    }

    fn empty(base: *RefCounted, allocator: Allocator) KreateLine {
        return .{
            .base = base,
            .allocator = allocator,
            .character = .init(),
            .character_name = .init(),
            .tone = .init(),
            .text = .init(),
            .line_id = .init(),
            .take = .init(),
            .language = .init(),
            .tags = .init(),
            .spans = .init(),
            .pauses = .init(),
        };
    }

    // lint: allow recursion: it calls the base's and the allocator's.
    pub fn destroy(line: *KreateLine, allocator: *Allocator) void {
        inline for (.{
            "character", "character_name", "tone",  "text",   "line_id", "take",
            "language",  "tags",           "spans", "pauses",
        }) |name| @field(line, name).deinit();
        line.base.destroy();
        allocator.destroy(line);
    }

    pub fn release(line: *KreateLine) void {
        objects.release(line);
    }

    /// The line at `place` of `output`, spoken by the node of `speaker_id`. The caller holds it.
    pub fn of(
        allocator: *Allocator,
        story: *const kreate.Story,
        output: *const Output,
        place: u32,
        speaker_id: ?u64,
    ) *KreateLine {
        assert(place < output.lines_count);
        const printed = &output.lines[place];
        const text = output.text_of(printed.text);
        const line = objects.make(KreateLine, allocator);
        line.speaker_id = speaker_id;
        line.glue = printed.glue;
        set(&line.text, text);
        set(&line.character_name, output.text_of(printed.speaker_name));
        set(&line.take, output.text_of(printed.take));
        set(&line.language, printed.language);
        if (printed.line_id) |id| set(&line.line_id, &id.digits);
        line.tone.deinit();
        line.tone = .fromUtf8(printed.tone);
        if (printed.speaker != kreate.output.none) line.set_character(story, printed.speaker);
        for (output.tags[printed.tags.start..][0..printed.tags.count]) |tag| {
            var word = variants.string_of(output.text_of(tag));
            defer word.deinit();
            _ = line.tags.append(word);
        }
        line.add_marks(output, printed, text);
        return line;
    }

    /// A rendered text template as a line that nobody says. The caller holds it.
    pub fn of_rendered(
        allocator: *Allocator,
        rendered: *const kreate.Rendered,
        language: []const u8,
    ) *KreateLine {
        const line = objects.make(KreateLine, allocator);
        set(&line.text, rendered.text());
        set(&line.language, language);
        line.add_spans(rendered.spans(), rendered.text());
        return line;
    }

    fn set_character(line: *KreateLine, story: *const kreate.Story, speaker: u32) void {
        const tree = &story.linked.tree;
        const declaration = story.linked.tables.characters[speaker].declaration.to_int();
        var buffer: [kreate.places.Path.bytes_max]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);
        const path: kreate.places.Path = .of(tree, declaration);
        // Every path fits `bytes_max`.
        path.write(tree, &writer) catch unreachable;
        set(&line.character, writer.buffered());
    }

    /// The spans and pauses, their places counted in characters, as Godot counts them.
    fn add_marks(
        line: *KreateLine,
        output: *const Output,
        printed: *const kreate.output.Line,
        text: []const u8,
    ) void {
        line.add_spans(output.spans[printed.spans.start..][0..printed.spans.count], text);
        for (output.pauses[printed.pauses.start..][0..printed.pauses.count]) |pause| {
            var mark: Dictionary = .init();
            defer mark.deinit();
            variants.put(&mark, "at", .init(i64, characters_in(text[0..pause.at])));
            variants.put(&mark, "seconds", .init(f64, pause.seconds));
            variants.append(&line.pauses, .init(Dictionary, mark));
        }
    }

    fn add_spans(line: *KreateLine, spans: []const kreate.output.Span, text: []const u8) void {
        for (spans) |span| {
            var mark: Dictionary = .init();
            defer mark.deinit();
            variants.put(&mark, "start", .init(i64, characters_in(text[0..span.start])));
            variants.put(&mark, "end", .init(i64, characters_in(text[0..span.end])));
            var style: StringName = .fromUtf8(span.style);
            defer style.deinit();
            variants.put(&mark, "style", .init(StringName, style));
            variants.append(&line.spans, .init(Dictionary, mark));
        }
    }

    // What a game reads.

    /// Null for narration, for a character without a node in the scene, and once the node is
    /// freed.
    pub fn get_speaker(line: *KreateLine) ?*Node {
        return actors.node_of(line.speaker_id orelse return null);
    }

    pub fn get_character(line: *KreateLine) String {
        return .copy(line.character);
    }

    pub fn get_character_name(line: *KreateLine) String {
        return .copy(line.character_name);
    }

    pub fn get_tone(line: *KreateLine) StringName {
        return .copy(line.tone);
    }

    pub fn get_text(line: *KreateLine) String {
        return .copy(line.text);
    }

    pub fn get_line_id(line: *KreateLine) String {
        return .copy(line.line_id);
    }

    pub fn get_take(line: *KreateLine) String {
        return .copy(line.take);
    }

    pub fn get_language(line: *KreateLine) String {
        return .copy(line.language);
    }

    pub fn get_tags(line: *KreateLine) PackedStringArray {
        return .copy(line.tags);
    }

    pub fn get_spans(line: *KreateLine) Array {
        return .copy(line.spans);
    }

    pub fn get_pauses(line: *KreateLine) Array {
        return .copy(line.pauses);
    }

    pub fn get_glue(line: *KreateLine) bool {
        return line.glue;
    }
};

fn set(target: *String, text: []const u8) void {
    target.deinit();
    target.* = variants.string_of(text);
}

fn characters_in(text: []const u8) i64 {
    // The story's text is checked when it is read.
    return @intCast(std.unicode.utf8CountCodepoints(text) catch unreachable);
}
