//! The language a story prints in (spec §10.5, §11.1.8): the source's, or that of a language
//! pack the host loaded. It is configuration, not state (§8.1): whatever the story works out
//! and keeps is the source language's, so a save, a hash and an option's path are the same in
//! every language, and a save holds none. Only what is printed, and what the host reads of
//! marked data (reads.zig), is the pack's.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const core_languages = @import("core").languages;
const story_module = @import("story.zig");
const loads = @import("loads.zig");
const state_module = @import("state.zig");

const Pack = compiler.pack_image.Pack;
pub const Direction = core_languages.Direction;
const Story = story_module.Story;
const none = state_module.none;

pub const Error = error{
    /// Within a step: a host's extern routine or function called it.
    EventInStep,
    /// A pick or a `resume` waits for its step: switch after it.
    StepPending,
    /// The pack was made for another linked story, or an older build of this one.
    PackOfAnotherStory,
};

/// Where a story test or a console finds the pack of a language (§11.2.3).
pub const PackSource = struct {
    context: *anyopaque,
    /// The pack of the language `code`, made for the story that plays, or null without one.
    /// The story reads it as long as it is in that language.
    find_pack: *const fn (context: *anyopaque, code: []const u8) ?*const Pack,

    pub fn find(source: PackSource, code: []const u8) ?*const Pack {
        assert(code.len > 0);
        const pack = source.find_pack(source.context, code) orelse return null;
        assert(std.mem.eql(u8, pack.parts.languages[0].text(), code));
        return pack;
    }
};

/// Prints in the language of `pack`, or in the source's for null. A menu that waits is offered
/// anew with its titles in it.
pub fn set(story: *Story, pack: ?*const Pack) Error!void {
    try check_moment(story);
    if (pack) |own| {
        const hash = compiler.linked_image.hash_of(story.linked);
        if (own.parts.story[0] != hash) return error.PackOfAnotherStory;
    }
    story.starting.set_pack(pack);
    assert(story.starting.source == story.linked);
    loads.collect_again(story);
}

/// The code of the source language of `linked`: English for a story that names none.
pub fn source_code(linked: *const compiler.story_linked.Linked) []const u8 {
    return if (linked.languages.len == 0) "en" else linked.languages[0].text();
}

/// Whether the story may change its language now.
pub fn check_moment(story: *const Story) error{ EventInStep, StepPending }!void {
    if (story.run.stepping) return error.EventInStep;
    if (story.run.picked != none or story.run.resumed) return error.StepPending;
}

/// Whether the story `linked` is written in, or translated to, the language `code`.
pub fn has(linked: *const compiler.story_linked.Linked, code: []const u8) bool {
    for (linked.languages) |*language| {
        if (std.mem.eql(u8, language.text(), code)) return true;
    }
    return std.mem.eql(u8, source_code(linked), code);
}

/// The code of the pack's language, or null for the source's.
pub fn code_of(story: *const Story) ?[]const u8 {
    const pack = story.starting.pack orelse return null;
    assert(pack.parts.languages.len > 0);
    return pack.parts.languages[0].text();
}

/// Which way the language the story prints in is written.
pub fn direction_of(story: *const Story) Direction {
    const code = code_of(story) orelse source_code(story.linked);
    assert(code.len > 0);
    // The link, and the load of an image or a pack, took only codes that are known.
    const language = core_languages.Language.find(code) catch unreachable;
    return language.direction();
}
