//! The language a story prints in (spec §10.5, §11.1.8): the source's, or that of a language
//! pack the host loaded. It is configuration, not state (§8.1): whatever the story works out
//! and keeps is the source language's, so a save, a hash and an option's path are the same in
//! every language, and a save holds none. Only what is printed, and what the host reads of
//! marked data (reads.zig), is the pack's.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const story_module = @import("story.zig");
const loads = @import("loads.zig");
const state_module = @import("state.zig");

const Pack = compiler.pack_image.Pack;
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

/// Prints in the language of `pack`, or in the source's for null. A menu that waits is offered
/// anew with its titles in it.
pub fn set(story: *Story, pack: ?*const Pack) Error!void {
    if (story.run.stepping) return error.EventInStep;
    if (story.run.picked != none or story.run.resumed) return error.StepPending;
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

/// The code of the pack's language, or null for the source's.
pub fn code_of(story: *const Story) ?[]const u8 {
    const pack = story.starting.pack orelse return null;
    assert(pack.parts.languages.len > 0);
    return pack.parts.languages[0].text();
}
