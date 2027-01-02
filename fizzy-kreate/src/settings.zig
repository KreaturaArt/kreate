//! What a person can choose, which fizzy shows and keeps with its own settings.

const std = @import("std");
const sdk = @import("fizzy_sdk");
const Value = sdk.settings.Value;

const id = "kreate";

const Settings = struct {
    hidden_information: Value([]const u8, .{
        .description = "The kinds of information that Problems leaves out, with spaces between " ++
            "them, such as runs_out.",
    }) = .init(""),
    next_problem_key: Value(bool, .{
        .description = "Ctrl+. (Cmd+. on a Mac) goes to the next problem of the story while one " ++
            "of its files is open.",
    }) = .init(true),
    shows_tags: Value(bool, .{
        .description = "The player shows the tags of a line behind it.",
    }) = .init(true),
    shows_watches: Value(bool, .{
        .description = "The player shows the values of the watched expressions below each turn.",
    }) = .init(false),
    runs_tests_always: Value(bool, .{
        .description = "The story tests run after each change of the story, and one that is " ++
            "changed runs again.",
    }) = .init(false),
    watched_expressions: Value([]const u8, .{
        .description = "What Variables watches: a line for each expression, with its story's " ++
            "path and a tab before it. It is changed there.",
    }) = .init(""),
    tutorial_folder: Value([]const u8, .{
        .description = "The folder of the kreatelings tutorial, which the tour continues in. " ++
            "It is set when the tour writes the lessons.",
    }) = .init(""),
};
const Schema = sdk.settings.Schema(Settings);

/// Those that aren't their defaults hold memory of fizzy's.
var values: Settings = .{};

pub fn set_up(host: *sdk.Host, owner: *sdk.Plugin) !void {
    Schema.load(host, id, &values);
    try Schema.register(host, owner, .{ .title = "kreate", .value = &values });
}

pub fn free() void {
    Schema.deinit(&values);
}

/// The kinds that aren't shown, with spaces between them.
pub fn hidden_information() []const u8 {
    return values.hidden_information.get();
}

pub fn has_next_problem_key() bool {
    return values.next_problem_key.get();
}

pub fn shows_tags() bool {
    return values.shows_tags.get();
}

pub fn shows_watches() bool {
    return values.shows_watches.get();
}

pub fn runs_tests_always() bool {
    return values.runs_tests_always.get();
}

/// Of every story, as watched.zig reads and writes them.
pub fn watched_expressions() []const u8 {
    return values.watched_expressions.get();
}

/// Of the tour, or empty before it wrote the lessons.
pub fn tutorial_folder() []const u8 {
    return values.tutorial_folder.get();
}

/// Shows all kinds but those in `kinds`, from now on.
pub fn set_hidden_information(kinds: []const u8) void {
    var changed = values;
    changed.hidden_information.set(kinds);
    keep(&changed);
}

pub fn set_shows_tags(shows: bool) void {
    var changed = values;
    changed.shows_tags.set(shows);
    keep(&changed);
}

pub fn set_shows_watches(shows: bool) void {
    var changed = values;
    changed.shows_watches.set(shows);
    keep(&changed);
}

pub fn set_runs_tests_always(runs: bool) void {
    var changed = values;
    changed.runs_tests_always.set(runs);
    keep(&changed);
}

pub fn set_watched_expressions(lines: []const u8) void {
    var changed = values;
    changed.watched_expressions.set(lines);
    keep(&changed);
}

pub fn set_tutorial_folder(folder: []const u8) void {
    var changed = values;
    changed.tutorial_folder.set(folder);
    keep(&changed);
}

/// Has fizzy keep the settings as `changed`, whose texts are copied.
fn keep(changed: *const Settings) void {
    const host = sdk.host();
    var blob: std.Io.Writer.Allocating = .init(host.arena());
    std.zon.stringify.serialize(.{
        .hidden_information = changed.hidden_information.get(),
        .next_problem_key = changed.next_problem_key.get(),
        .shows_tags = changed.shows_tags.get(),
        .shows_watches = changed.shows_watches.get(),
        .runs_tests_always = changed.runs_tests_always.get(),
        .watched_expressions = changed.watched_expressions.get(),
        .tutorial_folder = changed.tutorial_folder.get(),
    }, .{}, &blob.writer) catch return;
    Schema.applyZon(&values, blob.written());
    Schema.store(host, id, values);
}
