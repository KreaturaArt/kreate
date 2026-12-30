//! kreate's language server (spec §11.5): what `kreate lsp` serves an editor, over zigtools'
//! lsp-kit for the protocol's types and its JSON.
//!
//! It is the server without its process: `Server` takes one message at a time and writes its
//! answers to a writer, `Inbox` cuts messages out of the bytes that come in, and `Budget` is
//! the memory they take, all of it given at the start. The command (cli/lsp.zig) reads
//! standard input and reserves the memory; a test does neither.

pub const Budget = @import("budget.zig").Budget;
pub const Inbox = @import("inbox.zig").Inbox;
pub const Server = @import("server.zig").Server;
pub const limits = @import("limits.zig");

test {
    _ = @import("budget.zig");
    _ = @import("documents.zig");
    _ = @import("inbox_test.zig");
    _ = @import("server_test.zig");
    _ = @import("text_store.zig");
    _ = @import("transcript_test.zig");
}
