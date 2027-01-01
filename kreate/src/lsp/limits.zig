//! The language server's limits (spec §13.1, §11.5.9), beside those of the stories it serves.

const std = @import("std");
const assert = std.debug.assert;
const file_bytes_max = @import("core").limits.file_bytes_max;

/// Stories open at once; one more closes the one used longest ago.
pub const stories_max: u32 = 4;
/// How long no file of a story may change before it is linked.
pub const quiet_ms: u32 = 150;
/// How often the server looks for changes on the disk, which the system's file events make
/// cheap, and how often it reads the folders without an event.
pub const poll_ms: u32 = 250;
pub const rescan_ms: u32 = 1000;
/// A message of the editor's. A file at its size limit fits with every byte escaped as JSON
/// escapes a newline, as one of short lines or of quotes nearly is.
pub const message_bytes_max: u32 = 8 * 1024 * 1024;
/// A message's header: its length, and what else an editor may say.
pub const header_bytes_max: u32 = 4096;
/// Files the editor has open at once.
pub const documents_max: u32 = 256;
/// A file's URI: longer than a path of the systems served, escaped.
pub const uri_bytes_max: u32 = 8192;
/// What reading a message and making its answer may take. What an answer needs is bounded by
/// the limits of what it lists.
pub const request_bytes_max: u32 = 64 * 1024 * 1024;
/// A hover's text, and the lines it shows of a value or of a declaration.
pub const hover_bytes_max: u32 = 4096;
pub const hover_lines_max: u32 = 16;
/// What a completion offers at once: of more, those that match what is typed.
pub const completions_max: u32 = 256;
/// Snippets of a story's own (spec §3.7.5) that are offered: the first ones.
pub const snippets_max: u32 = 256;
/// Places that name one thing. Of more, the editor gets none, rather than some of them.
pub const references_max: u32 = 64 * 1024;
/// Declarations that a search gives: the best ones.
pub const symbols_max: u32 = 256;

/// Changed files that the editor may name at once: with more, each open story is looked at.
pub const watched_files_max: u32 = 1024;

/// What Ziggy's module may take to check a file or to lay it out: far more than for any that a
/// person writes, but not for every one of 1 MiB.
pub const ziggy_bytes_max: u32 = 64 * 1024 * 1024;
/// What is kept of the diagnostics it has for a file.
pub const ziggy_list_bytes_max: u32 = 16 * 1024;

/// Whether all memory is what 32 bits address, as in WebAssembly.
const is_small = @sizeOf(usize) == 4;
/// A story's share of the memory, unless `--story-memory` says otherwise, and what it may say.
pub const story_mebibytes_default: u32 = if (is_small) 512 else 1024;
pub const story_mebibytes_min: u32 = 16;
pub const story_mebibytes_max: u32 = if (is_small) 768 else 1024 * 1024;

comptime {
    assert(message_bytes_max > 2 * file_bytes_max);
    // A message read holds at most its own strings, and arrays that grew to hold them.
    assert(request_bytes_max >= 4 * message_bytes_max);
    assert(ziggy_bytes_max > 16 * file_bytes_max);
    assert(story_mebibytes_min <= story_mebibytes_default);
    assert(story_mebibytes_default <= story_mebibytes_max);
}
