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

/// Shows all kinds but those in `kinds`, from now on.
pub fn set_hidden_information(kinds: []const u8) void {
    keep(kinds, shows_tags());
}

pub fn set_shows_tags(shows: bool) void {
    keep(hidden_information(), shows);
}

/// Has fizzy keep the settings with these values.
fn keep(hidden_kinds: []const u8, tags_are_shown: bool) void {
    const host = sdk.host();
    var blob: std.Io.Writer.Allocating = .init(host.arena());
    std.zon.stringify.serialize(.{
        .hidden_information = hidden_kinds,
        .next_problem_key = has_next_problem_key(),
        .shows_tags = tags_are_shown,
    }, .{}, &blob.writer) catch return;
    Schema.applyZon(&values, blob.written());
    Schema.store(host, id, values);
}
