//! kreate's language server (spec §11.5): what `kreate lsp` serves an editor, over zigtools'
//! lsp-kit for the protocol's types and its JSON.
//!
//! It is the server without its process: `Server` takes one message at a time and writes its
//! answers to a writer, `Inbox` cuts messages out of the bytes that come in, and
//! `Reserved` is the memory they take, all of it given at the start. The command (cli/lsp.zig)
//! reads standard input and tells the time; a test does neither, and the program for WASI
//! (lsp_wasi.zig) has no time to tell. fizzy's plugin (fizzy-kreate) has it in the editor's own
//! process.

pub const Host = @import("host.zig").Host;
pub const Inbox = @import("inbox.zig").Inbox;
pub const Reserved = @import("reserved.zig").Reserved;
pub const Server = @import("server.zig").Server;
pub const options = @import("options.zig");
pub const limits = @import("limits.zig");
/// The pieces of script that a story itself lists.
pub const snippets_of_open_file = @import("snippets.zig").of_open_file;
pub const matches = @import("completions.zig").matches;
/// Whether a word can name something of a story.
pub const is_name = @import("compiler").story_files.is_name;
/// Every word of kreate's: the keywords, and the built-ins with their `@`.
pub const keywords = @import("core").keywords.keywords;
pub const builtins = @import("core").builtins.builtins;
pub const uri = @import("uri.zig");
pub const TextStore = @import("text_store.zig").TextStore;

test {
    _ = @import("budget.zig");
    _ = @import("completions.zig");
    _ = @import("completions_test.zig");
    _ = @import("completions_in_schema.zig");
    _ = @import("cursor.zig");
    _ = @import("cursor_in_data.zig");
    _ = @import("disk_news_test.zig");
    _ = @import("documents.zig");
    _ = @import("fields_in_data.zig");
    _ = @import("formatting.zig");
    _ = @import("host.zig");
    _ = @import("inbox_test.zig");
    _ = @import("moved.zig");
    _ = @import("open_story_test.zig");
    _ = @import("outlines.zig");
    _ = @import("page.zig");
    _ = @import("publishing_test.zig");
    _ = @import("ranges.zig");
    _ = @import("references_test.zig");
    _ = @import("region.zig");
    _ = @import("renames_test.zig");
    _ = @import("reports.zig");
    _ = @import("schema_files.zig");
    _ = @import("server_test.zig");
    _ = @import("snippets.zig");
    _ = @import("symbol_search.zig");
    _ = @import("text_store.zig");
    _ = @import("transcript_test.zig");
    _ = @import("uri.zig");
    _ = @import("ziggy_agreement_test.zig");
    _ = @import("ziggy_checks_test.zig");
    _ = @import("ziggy_files_test.zig");
    _ = @import("ziggy_readers_test.zig");
}
