//! The story's values by their paths, for a game (spec §11.1.4, §11.1.9): what a script calls
//! `coins`, `customer.who` or `cards.moth.name`. Reading is always possible, also for a bound
//! function and from a handler of `host_call`.

const godot = @import("godot");
const kreate = @import("kreate");
const reports = @import("reports.zig");
const variants = @import("variants.zig");
const KreateDirector = @import("director.zig").KreateDirector;

const Array = godot.builtin.Array;
const Heap = kreate.Heap;
const String = godot.builtin.String;
const Variant = godot.builtin.Variant;

/// The value at `path`: a variable's, whether an area, a cue or an option was seen, or a value of
/// a data file, its texts in the story's language. Null where nothing is.
// lint: allow recursion: it calls the story's.
pub fn get_value(director: *KreateDirector, path: String) Variant {
    const story = director.story_to_read("get_value") orelse return .nil;
    var buffer: [variants.text_bytes_max]u8 = undefined;
    const name = variants.bytes_of(path, &buffer) orelse "";
    var heap: Heap = .{ .words = &director.read_words };
    const value = read(story, "get_value", name, &heap) orelse return .nil;
    switch (value) {
        .data, .plural, .reference => {
            reports.failed("get_value: '{s}' is no single value: read what is in it, " ++
                "'{s}.NAME', or a plural with plural_of", .{ name, name });
            return .nil;
        },
        else => return variants.variant_of(story, &heap, value),
    }
}

/// The items of the set at `path`, also where it has one, which `get_value` gives alone.
pub fn get_items(director: *KreateDirector, path: String) Array {
    const story = director.story_to_read("get_items") orelse return variants.array_of_names();
    var buffer: [variants.text_bytes_max]u8 = undefined;
    const name = variants.bytes_of(path, &buffer) orelse "";
    var heap: Heap = .{ .words = &director.read_words };
    const value = read(story, "get_items", name, &heap) orelse return variants.array_of_names();
    if (value == .set) return variants.names_of(story, &heap, value.set);
    reports.failed("get_items: '{s}' holds no items", .{name});
    return variants.array_of_names();
}

/// The form of the plural text at `path` for `number`, in the story's language.
// lint: allow recursion: it calls the story's.
pub fn plural_of(director: *KreateDirector, number: Variant, path: String) String {
    const story = director.story_to_read("plural_of") orelse return .init();
    var buffer: [variants.text_bytes_max]u8 = undefined;
    const name = variants.bytes_of(path, &buffer) orelse "";
    var heap: Heap = .{ .words = &director.read_words };
    const count = variants.value_of(story, number, &heap) catch |failure| {
        reports.failed("plural_of: {t}", .{failure});
        return .init();
    };
    const form = story.plural_of(count, name, &heap) catch |failure| {
        reports.failed("plural_of: {s}: {t}", .{ name, failure });
        return .init();
    } orelse {
        reports.failed("plural_of: nothing is called '{s}'", .{name});
        return .init();
    };
    return variants.string_of(heap.text_bytes(form.text));
}

/// Sets the variable at `path`: an item by its name, `&"herring"`, a set by an array of them.
/// A menu that waits is offered as the change makes it.
// lint: allow recursion: it calls the story's.
pub fn set_value(director: *KreateDirector, path: String, given: Variant) bool {
    const story = director.story_for("set_value") orelse return false;
    var buffer: [variants.text_bytes_max]u8 = undefined;
    const name = variants.bytes_of(path, &buffer) orelse "";
    var heap: Heap = .{ .words = &director.words };
    const value = variants.value_of(story, given, &heap) catch |failure| {
        reports.failed("set_value: {s}: {t}", .{ name, failure });
        return false;
    };
    if (name.len == 0 or story.find_variable(name) == null) {
        reports.failed("set_value: no variable is called '{s}'", .{name});
        return false;
    }
    story.set_value(name, value, &heap) catch |failure| {
        reports.failed("set_value: {s}: {t}", .{ name, failure });
        return false;
    };
    // The next line of the step reads it; no menu waits.
    if (story.run.stepping) return true;
    director.refresh_menu();
    director.go_on();
    return true;
}

fn read(
    story: *const kreate.Story,
    call: []const u8,
    name: []const u8,
    heap: *Heap,
) ?kreate.Value {
    if (name.len == 0) return null;
    return story.get_value(name, heap) catch |failure| {
        reports.failed("{s}: {s}: {t}", .{ call, name, failure });
        return null;
    };
}
