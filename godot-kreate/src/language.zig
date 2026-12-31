//! The language that the story prints in (spec §12.4, §10.5): Godot's own, `TranslationServer`'s
//! locale, unless the game sets one. It changes between steps: one that is set while a pick waits
//! for its step comes after it.

const std = @import("std");
const assert = std.debug.assert;
const godot = @import("godot");
const kreate = @import("kreate");
const reports = @import("reports.zig");
const variants = @import("variants.zig");
const KreateDirector = @import("director.zig").KreateDirector;

const Node = godot.class.Node;
const PackedStringArray = godot.builtin.PackedStringArray;
const String = godot.builtin.String;
const TranslationServer = godot.class.TranslationServer;

/// The parts of a locale, `zh_Hans_CN` and what follows, at most.
const locale_parts_max = 8;

/// Has the story print in the language `code`, `de_AT`, whatever Godot's is, or in Godot's again
/// for an empty text. False for one the story isn't in.
pub fn set_language(director: *KreateDirector, code: String) bool {
    const story = director.story_for("set_language") orelse return false;
    var buffer: [variants.text_bytes_max]u8 = undefined;
    const name = variants.bytes_of(code, &buffer) orelse "";
    if (name.len > 0 and !kreate.languages.has(story.linked, name)) {
        reports.failed("set_language: the story isn't in '{s}'", .{name});
        return false;
    }
    director.language_set.deinit();
    director.language_set = .copy(code);
    follow(director);
    return true;
}

/// The code of the language that the story prints in.
pub fn get_language(director: *KreateDirector) String {
    const story = director.story_to_read("get_language") orelse return .init();
    return variants.string_of(story.language() orelse kreate.languages.source_code(story.linked));
}

/// The codes of the story's languages, the one it is written in first, for a menu of them.
pub fn get_languages(director: *KreateDirector) PackedStringArray {
    var codes: PackedStringArray = .init();
    const story = director.story_to_read("get_languages") orelse return codes;
    if (story.linked.languages.len == 0) add(&codes, kreate.languages.source_code(story.linked));
    for (story.linked.languages) |*language| add(&codes, language.text());
    return codes;
}

fn add(codes: *PackedStringArray, code: []const u8) void {
    var text = variants.string_of(code);
    defer text.deinit();
    _ = codes.append(text);
}

/// Whether that language is written from right to left.
pub fn is_right_to_left(director: *KreateDirector) bool {
    const story = director.story_to_read("is_right_to_left") orelse return false;
    return story.direction() == .right_to_left;
}

/// Godot tells every node when its language changes.
pub fn notification(director: *KreateDirector, what: i32, _: bool) void {
    if (what != Node.NOTIFICATION_TRANSLATION_CHANGED) return;
    if (director.playing != null) follow(director);
}

/// The story takes up the language it is to print in, as soon as it can.
fn follow(director: *KreateDirector) void {
    director.language_due = true;
    // A bound function that changes it: the call that asks the function goes on, and sees it.
    if (!director.asking) director.go_on();
}

/// Changes the language, if it is another one and the story is between its steps.
pub fn take_up(director: *KreateDirector) void {
    const story = &director.playing.?.story;
    if (!director.language_due) return;
    kreate.languages.check_moment(story) catch return;
    director.language_due = false;
    const place = place_wanted(director);
    const linked = story.linked;
    const written_in = kreate.languages.source_code(linked);
    const code = if (place == 0) written_in else linked.languages[place].text();
    if (std.mem.eql(u8, story.language() orelse written_in, code)) return;
    // Without a pack, it is the language the story is written in.
    const pack = if (place == 0) null else director.playing.?.translations.find(place);
    // The moment is right, and the pack was made for this story.
    story.set_language(pack) catch unreachable;
    director.refresh_menu();
}

/// The place among the story's languages of the one it is to print in: 0 for the one it is
/// written in, also where it isn't in Godot's.
fn place_wanted(director: *KreateDirector) u32 {
    const linked = director.playing.?.story.linked;
    var buffer: [variants.text_bytes_max]u8 = undefined;
    const set = variants.bytes_of(director.language_set, &buffer) orelse "";
    if (set.len > 0) return place_of(linked, set) orelse 0;
    var locale = TranslationServer.getLocale();
    defer locale.deinit();
    const whole = variants.bytes_of(locale, &buffer) orelse "";
    // `sr_Latn_RS@latin`, then `sr_Latn_RS`, `sr_Latn` and `sr`.
    var code = whole[0 .. std.mem.indexOfScalar(u8, whole, '@') orelse whole.len];
    for (0..locale_parts_max) |_| {
        if (code.len == 0) return 0;
        if (place_of(linked, code)) |place| return place;
        code = code[0 .. std.mem.lastIndexOfScalar(u8, code, '_') orelse return 0];
    }
    return 0;
}

fn place_of(linked: *const kreate.Linked, code: []const u8) ?u32 {
    for (linked.languages, 0..) |*language, place| {
        if (std.mem.eql(u8, language.text(), code)) return @intCast(place);
    }
    return null;
}
