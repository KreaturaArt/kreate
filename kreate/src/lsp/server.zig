//! The language server (spec §11.5): takes an editor's messages one at a time, in order, and
//! writes its answers. It does no input of its own and allocates nothing outside its budget:
//! each message is read and answered in the same memory as the one before.
//!
//! A message it can't read or answer gets an error and is logged, and the server goes on; only
//! an editor that reads no more ends it. Between messages, `tick` looks at the stories' files
//! on the disk and links the stories that changed. What is Ziggy's own in a Ziggy file is found
//! by Ziggy's module (ziggy_checks.zig, formatting.zig).

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const lsp = @import("lsp");
const Budget = @import("budget.zig").Budget;
const answers = @import("answers.zig");
const code_actions = @import("code_actions.zig");
const completions = @import("completions.zig");
const disk_news = @import("disk_news.zig");
const documents_module = @import("documents.zig");
const formatting = @import("formatting.zig");
const Host = @import("host.zig").Host;
const limits = @import("limits.zig");
const open_story = @import("open_story.zig");
const outlines = @import("outlines.zig");
const OpenStory = @import("open_story.zig").OpenStory;

const story_files = compiler.story_files;
const types = lsp.types;
const Allocator = std.mem.Allocator;
const Documents = documents_module.Documents;
const ErrorCode = lsp.JsonRPCMessage.Response.Error.Code;
const FixedBufferAllocator = std.heap.FixedBufferAllocator;
const Id = lsp.JsonRPCMessage.ID;
const Language = documents_module.Language;
const publishing = @import("publishing.zig");
const references = @import("references.zig");
const renames = @import("renames.zig");
const symbol_search = @import("symbol_search.zig");
const Stories = @import("stories.zig").Stories;
const Timestamp = std.Io.Timestamp;
const ziggy_checks = @import("ziggy_checks.zig");

const Entry = story_files.Entry;
const Sink = compiler.story_diagnostics.Sink;

pub const Error = std.Io.Writer.Error;

/// The requests the server answers, by their methods.
const Request = union(enum) {
    initialize: types.InitializeParams,
    shutdown,
    @"completionItem/resolve": types.completion.Item,
    @"textDocument/codeAction": types.CodeAction.Params,
    @"textDocument/completion": types.completion.Params,
    @"textDocument/definition": types.Definition.Params,
    @"textDocument/documentSymbol": types.DocumentSymbol.Params,
    @"textDocument/formatting": types.document_formatting.Params,
    @"textDocument/hover": types.Hover.Params,
    @"textDocument/prepareRename": types.prepare_rename.Params,
    @"textDocument/references": types.reference.Params,
    @"textDocument/rename": types.rename.Params,
    @"workspace/executeCommand": types.workspace.execute_command.Params,
    @"workspace/symbol": types.workspace.Symbol.Params,
    other: lsp.MethodWithParams,
};

/// The notifications it takes; it passes over any other.
const Notification = union(enum) {
    initialized: types.InitializedParams,
    exit,
    @"textDocument/didOpen": types.TextDocument.DidOpenParams,
    @"textDocument/didChange": types.TextDocument.DidChangeParams,
    @"textDocument/didClose": types.TextDocument.DidCloseParams,
    @"workspace/didChangeWatchedFiles": types.workspace.did_change_watched_files.Params,
    @"kreate/quiet",
    other: lsp.MethodWithParams,
};

const Message = lsp.Message(Request, Notification, .{});

const code_not_initialized: ErrorCode =
    @fromBackingInt(@backingInt(types.ErrorCodes.ServerNotInitialized));
const code_request_failed: ErrorCode =
    @fromBackingInt(@backingInt(types.LSPErrorCodes.RequestFailed));

/// Left-out fields are written as left out, not as `null`.
pub const stringify_options: std.json.Stringify.Options = .{ .emit_null_optional_fields = false };

pub const Phase = enum {
    /// Until `initialize`, which must come first.
    started,
    running,
    /// After `shutdown`: only `exit` is to come.
    shut_down,
    /// After `exit`.
    exited,
    /// After an `exit` without a `shutdown`, which is an error.
    exited_early,
};

/// Whether a completion was asked for because `character` was typed.
fn is_typed(params: *const types.completion.Params, character: []const u8) bool {
    const context = params.context orelse return false;
    if (context.triggerKind != .TriggerCharacter) return false;
    return std.mem.eql(u8, context.triggerCharacter orelse return false, character);
}

/// Whether the editor would have a text in Markdown rather than plain, the first of `formats`
/// being the one it prefers.
fn prefers_markdown(formats: ?[]const types.MarkupKind) bool {
    for (formats orelse &.{}) |format| {
        switch (format) {
            .markdown => return true,
            .plaintext => return false,
            .unknown_value => {},
        }
    }
    return false;
}

/// Why a request failed that lists places.
fn reason_of(failure: references.Error) []const u8 {
    return switch (failure) {
        error.OutOfMemory => "there is no memory for the answer",
        error.TooManyReferences => "too many places to list",
    };
}

pub const Server = struct {
    documents: Documents,
    stories: Stories,
    /// What a changed script's diagnostics are gathered in.
    sink: Sink,
    request: FixedBufferAllocator,
    refusal: []u8,
    /// The answers, for the editor.
    out: *std.Io.Writer,
    /// What the server has to say of itself, for whoever sets an editor up.
    log: *std.Io.Writer,
    phase: Phase = .started,
    /// How many times a story was linked.
    links_count: u64 = 0,
    /// What the editor counts a line's columns in.
    encoding: lsp.offsets.Encoding = .@"utf-16",
    /// Whether the editor can be asked to tell of files that change on the disk.
    tells_disk_news: bool = false,
    /// Whether it ever said that no change came for a while, as a host without time asks it to.
    tells_quiet: bool = false,
    /// Whether the editor shows Markdown in a hover, and in what it says of a completion item.
    takes_markdown: bool = false,
    takes_markdown_items: bool = false,
    /// Whether it can be told to leave a completion's lines as they are.
    takes_texts_as_is: bool = false,
    /// Whether the editor asks what a rename would change before it asks for it.
    prepares_renames: bool = false,
    /// Whether the editor takes a code action with its edit, and shows a place when asked to.
    takes_actions: bool = false,
    shows_places: bool = false,
    /// How many requests the editor got.
    requests_count: u32 = 0,
    checks: ziggy_checks.Checks,

    /// The server must stay where it is once it took a message, as its stories do.
    pub fn init(
        budget: *const Budget,
        host: Host,
        out: *std.Io.Writer,
        log: *std.Io.Writer,
    ) Server {
        assert(budget.refusal.len > 0);
        return .{
            .documents = .init(budget.documents),
            .stories = .init(host, budget.scratch, budget.stories),
            .sink = .init(budget.scratch.diagnostics),
            .request = .init(budget.request),
            .refusal = budget.refusal,
            .out = out,
            .log = log,
            .checks = .init(budget.checks),
        };
    }

    pub fn deinit(server: *Server) void {
        server.stories.deinit();
        server.* = undefined;
    }

    pub fn has_exited(server: *const Server) bool {
        return server.phase == .exited or server.phase == .exited_early;
    }

    /// Takes the message `json`, which holds until this returns, at the time `now` of the
    /// `awake` clock.
    pub fn receive(server: *Server, json: []const u8, now: Timestamp) Error!void {
        assert(!server.has_exited());
        server.request.reset();
        const arena = server.request.allocator();
        const options: std.json.ParseOptions = .{ .ignore_unknown_fields = true };
        const message = Message.parseFromSliceLeaky(arena, json, options) catch |failure|
            return server.refuse_message(json, failure);
        switch (message) {
            .request => |request| {
                try server.answer(arena, request.id, &request.params, now);
            },
            .notification => |notification| try server.take(&notification.params, now),
            // All it is asked is to show a place, and it says whether it did.
            .response => {},
        }
        try ziggy_checks.run(server);
    }

    /// Does what waits for its time: looks for files that changed on the disk, and links each
    /// story that was quiet for long enough.
    pub fn tick(server: *Server, now: Timestamp) Error!void {
        const stories = &server.stories;
        for (0..limits.stories_max) |position| {
            const index: u32 = @intCast(position);
            if (!stories.is_open[index]) continue;
            server.request.reset();
            try server.look(index, now, .once_quiet);
            try ziggy_checks.run(server);
            server.request.reset();
            if (stories.is_due(index, now)) try server.link_story(index);
        }
    }

    /// Links each open story that changed, now that the client says that it is quiet.
    fn settle_all(server: *Server, now: Timestamp) Error!void {
        const stories = &server.stories;
        for (0..limits.stories_max) |position| {
            const index: u32 = @intCast(position);
            if (!stories.is_open[index]) continue;
            server.request.reset();
            try server.look_at_once(index, now);
            try ziggy_checks.run(server);
            server.request.reset();
            if (stories.stories[index].changed_at != null) try server.link_story(index);
        }
    }

    /// Links the open story at `index` if it changed, without waiting until it is quiet.
    fn settle(server: *Server, index: u32, now: Timestamp) Error!void {
        if (server.stories.host.keeps_time) {
            try server.look(index, now, .once_quiet);
        } else try server.look_at_once(index, now);
        if (server.stories.stories[index].changed_at != null) try server.link_story(index);
    }

    /// Looks for changed files without a wait. A client that reads the files for the server
    /// is only made to when it said that some changed, if it does say so.
    fn look_at_once(server: *Server, index: u32, now: Timestamp) Error!void {
        assert(!server.stories.host.keeps_time);
        if (server.tells_disk_news and !server.stories.stories[index].is_noticed()) return;
        try server.look(index, now, .now);
    }

    /// Looks for files of an open story that changed on the disk.
    fn look(server: *Server, index: u32, now: Timestamp, when: open_story.When) Error!void {
        const story = &server.stories.stories[index];
        const changed_at = story.changed_at;
        const result = story.watch(&server.stories.host, now, when);
        if (!std.meta.eql(changed_at, story.changed_at)) ziggy_checks.mark_story(server, index);
        const failure = result orelse return;
        try server.say("can't read the files of '{s}': {t}", .{ story.place.root, failure });
    }

    /// How long a `tick` has nothing to do at most, or null while it never has.
    pub fn wait(server: *const Server, now: Timestamp) ?std.Io.Duration {
        return server.stories.wait(now);
    }

    fn link_story(server: *Server, index: u32) Error!void {
        const stories = &server.stories;
        const story = &stories.stories[index];
        story.changed_at = null;
        const files = stories.files_of(&server.documents, index);
        if (files.len == 0) return;
        server.links_count += 1;
        const number = server.links_count;
        const link = story.relink(&stories.scratch, files, number) catch |failure| {
            switch (failure) {
                error.StoryTooBig => {
                    try server.publish(publishing.clear(server, index, .linked));
                    if (story.is_said_too_big) return;
                    story.is_said_too_big = true;
                    return server.show_too_big(story);
                },
            }
        };
        try server.publish(publishing.publish_link(server, index, link));
    }

    /// Goes on without the diagnostics there is no memory for.
    pub fn publish(server: *Server, result: publishing.Error!void) Error!void {
        result catch |failure| switch (failure) {
            error.WriteFailed => |write_failed| return write_failed,
            error.OutOfMemory => try server.say("no memory for a story's diagnostics", .{}),
        };
    }

    /// Tells whoever writes that a story is only checked file by file from now on.
    fn show_too_big(server: *Server, story: *const OpenStory) Error!void {
        const mebibyte = 1024 * 1024;
        var buffer: [limits.uri_bytes_max + 256]u8 = undefined;
        const format = "the story in {s} isn't linked: it needs {d} MiB or more, and the " ++
            "language server has {d} for it ('kreate lsp --story-memory MIB')";
        const text = std.fmt.bufPrint(&buffer, format, .{
            story.place.root,
            // The links have three quarters of the story's memory.
            std.math.divCeil(u64, story.needed_bytes * 4, 3 * mebibyte) catch unreachable,
            (story.links.len + story.region.memory.len) / mebibyte,
        }) catch unreachable;
        try server.notify("window/showMessage", types.window.ShowMessageParams, .{
            .type = .Warning,
            .message = text,
        });
    }

    /// Sends a notification, made in what is left of the memory for requests.
    pub fn notify(
        server: *Server,
        comptime method: []const u8,
        comptime Params: type,
        params: Params,
    ) Error!void {
        const arena = server.request.allocator();
        const options = stringify_options;
        lsp.writeNotification(server.out, arena, method, Params, params, options) catch |failure| {
            switch (failure) {
                error.WriteFailed => |write_failed| return write_failed,
                error.OutOfMemory => try server.say("'{s}' is too long to send", .{method}),
            }
        };
    }

    /// Sends a request, made in what is left of the memory for requests.
    pub fn ask(
        server: *Server,
        comptime method: []const u8,
        comptime Params: type,
        params: Params,
    ) Error!void {
        const arena = server.request.allocator();
        const options = stringify_options;
        server.requests_count +%= 1;
        const id: Id = .{ .number = server.requests_count };
        lsp.writeRequest(server.out, arena, id, method, Params, params, options) catch |failure| {
            switch (failure) {
                error.WriteFailed => |write_failed| return write_failed,
                error.OutOfMemory => try server.say("'{s}' is too long to send", .{method}),
            }
        };
    }

    /// Says that a message of `bytes` bytes was passed over, being too long.
    pub fn refuse_too_long(server: *Server, bytes: u64) Error!void {
        var buffer: [128]u8 = undefined;
        const format = "a message of {d} bytes is too long";
        const text = std.fmt.bufPrint(&buffer, format, .{bytes}) catch unreachable;
        try server.refuse(null, .invalid_request, text);
    }

    /// Says that what came starts no message.
    pub fn refuse_headerless(server: *Server) Error!void {
        try server.refuse(null, .parse_error, "a message without a Content-Length header");
    }

    /// Answers a message that can't be read: a request with its ID, if that can be read.
    fn refuse_message(server: *Server, json: []const u8, failure: anyerror) Error!void {
        const Head = struct { id: ?Id = null, method: ?[]const u8 = null };
        server.request.reset();
        const arena = server.request.allocator();
        const options: std.json.ParseOptions = .{ .ignore_unknown_fields = true };
        const head = std.json.parseFromSliceLeaky(Head, arena, json, options) catch
            return server.refuse(null, .parse_error, @errorName(failure));
        if (head.id) |id| return server.refuse(id, .invalid_params, @errorName(failure));
        const method = head.method orelse "a message without a method";
        // A notification gets no answer.
        try server.say("{s} is passed over: {t}", .{ method, failure });
    }

    fn refuse(server: *Server, id: ?Id, code: ErrorCode, text: []const u8) Error!void {
        assert(text.len > 0);
        try server.say("refused: {s}", .{text});
        var memory: FixedBufferAllocator = .init(server.refusal);
        lsp.writeErrorResponse(server.out, memory.allocator(), id, .{
            .code = code,
            .message = text,
        }, stringify_options) catch |failure| switch (failure) {
            error.WriteFailed => |write_failed| return write_failed,
            // An ID longer than any editor's: the editor gets no answer, as with no ID.
            error.OutOfMemory => try server.say("no room to answer a refused request", .{}),
        };
    }

    pub fn say(server: *Server, comptime format: []const u8, arguments: anytype) Error!void {
        try server.log.print("kreate lsp: " ++ format ++ "\n", arguments);
        try server.log.flush();
    }

    /// Refuses a request that may not come now.
    fn is_out_of_turn(server: *Server, id: Id, request: *const Request) Error!bool {
        const code, const text = switch (server.phase) {
            .started => .{ code_not_initialized, "'initialize' comes first" },
            .running => .{ ErrorCode.invalid_request, "'initialize' comes once" },
            .shut_down => .{ ErrorCode.invalid_request, "only 'exit' follows 'shutdown'" },
            .exited, .exited_early => unreachable,
        };
        const is_first = request.* == .initialize;
        if (server.phase == .started and is_first) return false;
        if (server.phase == .running and !is_first) return false;
        try server.refuse(id, code, text);
        return true;
    }

    fn answer(
        server: *Server,
        arena: Allocator,
        id: Id,
        request: *const Request,
        now: Timestamp,
    ) Error!void {
        if (try server.is_out_of_turn(id, request)) return;
        switch (request.*) {
            .initialize => |*params| {
                try server.respond(arena, id, "initialize", server.initialize(arena, params));
                server.phase = .running;
            },
            .shutdown => {
                try server.respond(arena, id, "shutdown", null);
                server.phase = .shut_down;
            },
            .@"textDocument/completion" => |*params| {
                const list = try server.complete(params, now) orelse
                    return server.respond_value(id, .null);
                const result: lsp.ResultType("textDocument/completion") =
                    .{ .completion_list = list };
                try server.respond(arena, id, "textDocument/completion", result);
            },
            .@"completionItem/resolve" => |*item| {
                try server.respond(arena, id, "completionItem/resolve", try server.explain(item));
            },
            .@"textDocument/definition" => |*params| {
                const found = try server.define(params, now) orelse
                    return server.respond_value(id, .null);
                const result: types.Definition.Result = .{ .definition = .{ .location = found } };
                try server.respond(arena, id, "textDocument/definition", result);
            },
            .@"textDocument/formatting" => |*params| {
                const slot = server.documents.find(params.textDocument.uri) orelse
                    return server.respond_value(id, .null);
                const edits = try server.format_file(slot);
                try server.respond(arena, id, "textDocument/formatting", edits);
            },
            .@"textDocument/hover" => |*params| {
                const result = try server.hover(params, now) orelse
                    return server.respond_value(id, .null);
                try server.respond(arena, id, "textDocument/hover", result);
            },
            .@"textDocument/references" => |*params| try server.refer(id, params, now),
            .@"textDocument/prepareRename" => |*params| try server.prepare_rename(id, params, now),
            .@"textDocument/rename" => |*params| try server.rename(id, params, now),
            .@"textDocument/documentSymbol" => |*params| try server.outline(id, params),
            .@"textDocument/codeAction" => |*params| try server.offer_actions(id, params, now),
            .@"workspace/executeCommand" => |*params| try server.execute(id, params),
            .@"workspace/symbol" => |*params| try server.search(id, params.query),
            .other => try server.refuse(id, .method_not_found, "the server has no such request"),
        }
    }

    fn complete(
        server: *Server,
        params: *const types.completion.Params,
        now: Timestamp,
    ) Error!?types.completion.List {
        const place = try server.question_of(params.textDocument.uri, params.position, now) orelse
            return null;
        // It stands between any two words, but only a marker waits for one.
        const is_in_schema = server.documents.documents[place.slot].language == .schema;
        if (is_typed(params, " ") and !is_in_schema) return null;
        return answers.complete(server, &place) catch |failure| {
            switch (failure) {
                error.OutOfMemory => try server.say("no memory for a completion", .{}),
            }
            return null;
        };
    }

    /// A completion's item with what it means.
    fn explain(server: *Server, item: *const types.completion.Item) Error!types.completion.Item {
        return completions.resolve(server, item) catch |failure| {
            switch (failure) {
                error.OutOfMemory => try server.say("no memory for a completion", .{}),
            }
            return item.*;
        };
    }

    fn define(
        server: *Server,
        params: *const types.Definition.Params,
        now: Timestamp,
    ) Error!?types.Location {
        const place = try server.question_of(params.textDocument.uri, params.position, now) orelse
            return null;
        return answers.define(server, &place) catch |failure| {
            switch (failure) {
                error.OutOfMemory => try server.say("no memory to find a definition", .{}),
            }
            return null;
        };
    }

    /// Every place that names what is at a place, which only kreate knows.
    fn refer(
        server: *Server,
        id: Id,
        params: *const types.reference.Params,
        now: Timestamp,
    ) Error!void {
        const slot, const index = try server.place_of(params.textDocument.uri, now) orelse
            return server.respond_value(id, .null);
        const has_declaration = params.context.includeDeclaration;
        const find = references.find;
        const found = find(server, index, slot, params.position, has_declaration) catch |failure|
            return server.refuse(id, code_request_failed, reason_of(failure));
        const arena = server.request.allocator();
        try server.respond(arena, id, "textDocument/references", found);
    }

    fn hover(
        server: *Server,
        params: *const types.Hover.Params,
        now: Timestamp,
    ) Error!?types.Hover {
        const place = try server.question_of(params.textDocument.uri, params.position, now) orelse
            return null;
        return answers.hover(server, &place) catch |failure| {
            switch (failure) {
                error.OutOfMemory => try server.say("no memory for a hover", .{}),
            }
            return null;
        };
    }

    /// The name that a rename would change, or why it would change none.
    fn prepare_rename(
        server: *Server,
        id: Id,
        params: *const types.prepare_rename.Params,
        now: Timestamp,
    ) Error!void {
        const slot, const index = try server.settled_place_of(params.textDocument.uri, now) orelse
            return server.respond_value(id, .null);
        const place: renames.Place = .{ .story = index, .slot = slot, .position = params.position };
        const prepared = renames.prepare(server, place) catch |failure|
            return server.refuse(id, code_request_failed, reason_of(failure));
        const name = switch (prepared) {
            .refusal => |refusal| return server.refuse(id, code_request_failed, refusal),
            .name => |name| name,
        };
        const arena = server.request.allocator();
        try server.respond(arena, id, "textDocument/prepareRename", .{
            .prepare_rename_placeholder = .{ .range = name.range, .placeholder = name.spelling },
        });
    }

    /// The edit that renames what is at a place, and then what else is to do.
    fn rename(
        server: *Server,
        id: Id,
        params: *const types.rename.Params,
        now: Timestamp,
    ) Error!void {
        const slot, const index = try server.settled_place_of(params.textDocument.uri, now) orelse
            return server.refuse(id, code_request_failed, "the file is in no story");
        const place: renames.Place = .{ .story = index, .slot = slot, .position = params.position };
        const renamed = renames.rename(server, place, params.newName) catch |failure|
            return server.refuse(id, code_request_failed, reason_of(failure));
        const edit = switch (renamed) {
            .refusal => |refusal| return server.refuse(id, code_request_failed, refusal),
            .edit => |edit| edit,
        };
        try server.respond(server.request.allocator(), id, "textDocument/rename", edit.changes);
        const news = edit.news orelse return;
        try server.notify("window/showMessage", types.window.ShowMessageParams, .{
            .type = .Warning,
            .message = news,
        });
    }

    /// What an open file declares, whatever its story is.
    fn outline(server: *Server, id: Id, params: *const types.DocumentSymbol.Params) Error!void {
        const slot = server.documents.find(params.textDocument.uri) orelse
            return server.respond_value(id, .null);
        const found = outlines.find(server, slot) catch |failure|
            return server.refuse(id, code_request_failed, reason_of(failure));
        const symbols = found orelse return server.respond_value(id, .null);
        const arena = server.request.allocator();
        try server.respond(arena, id, "textDocument/documentSymbol", .{
            .document_symbols = symbols,
        });
    }

    /// What the open stories declare that fits `query`.
    fn search(server: *Server, id: Id, query: []const u8) Error!void {
        const symbols = symbol_search.find(server, query) catch |failure|
            return server.refuse(id, code_request_failed, reason_of(failure));
        const arena = server.request.allocator();
        try server.respond(arena, id, "workspace/symbol", .{ .workspace_symbols = symbols });
    }

    /// What may be done about the diagnostics at a place.
    fn offer_actions(
        server: *Server,
        id: Id,
        params: *const types.CodeAction.Params,
        now: Timestamp,
    ) Error!void {
        if (!server.takes_actions) return server.respond_value(id, .null);
        const slot, const index = try server.settled_place_of(params.textDocument.uri, now) orelse
            return server.respond_value(id, .null);
        const actions = code_actions.find(server, index, slot, params) catch |failure|
            return server.refuse(id, code_request_failed, reason_of(failure));
        try server.respond(server.request.allocator(), id, "textDocument/codeAction", actions);
    }

    /// Asks the editor to show a place, which is the one command there is.
    fn execute(
        server: *Server,
        id: Id,
        params: *const types.workspace.execute_command.Params,
    ) Error!void {
        const arena = server.request.allocator();
        if (!std.mem.eql(u8, params.command, code_actions.show_command)) {
            return server.refuse(id, .invalid_params, "the server has no such command");
        }
        const location = code_actions.location_of(arena, params.arguments) orelse
            return server.refuse(id, .invalid_params, "the command takes one place");
        try server.respond_value(id, .null);
        try server.ask("window/showDocument", types.window.show_document.Params, .{
            .uri = location.uri,
            .takeFocus = true,
            .selection = location.range,
        });
    }

    fn format_file(server: *Server, slot: u32) Error!?[]const types.TextEdit {
        return formatting.edits_of(server, slot) catch |failure| {
            switch (failure) {
                error.OutOfMemory => try server.say("no memory to format a file", .{}),
            }
            return null;
        };
    }

    /// Where a question is about, in a file that need not be in a story.
    fn question_of(
        server: *Server,
        uri: []const u8,
        position: types.Position,
        now: Timestamp,
    ) Error!?answers.Place {
        const slot = server.documents.find(uri) orelse return null;
        const found = try server.place_of(uri, now);
        const story = if (found) |place| place[1] else null;
        return .{ .slot = slot, .story = story, .position = position };
    }

    /// The slot of the open file `uri`, and its story, which counts as used by this. One that
    /// was closed is opened again, and answers once it is linked.
    fn place_of(server: *Server, uri: []const u8, now: Timestamp) Error!?struct { u32, u32 } {
        const slot = server.documents.find(uri) orelse return null;
        if (server.stories.find(&server.documents, slot) == null) try server.touch(slot, now);
        const index = server.stories.find(&server.documents, slot) orelse return null;
        assert(server.stories.use(&server.documents, slot, now) == index);
        // Nothing else would link it.
        if (!server.stories.host.keeps_time and !server.tells_quiet) try server.settle(index, now);
        return .{ slot, index };
    }

    /// As `place_of`, once the story is linked from its files as they are now.
    fn settled_place_of(
        server: *Server,
        uri: []const u8,
        now: Timestamp,
    ) Error!?struct { u32, u32 } {
        const slot, const index = try server.place_of(uri, now) orelse return null;
        try server.settle(index, now);
        return .{ slot, index };
    }

    fn respond(
        server: *Server,
        arena: Allocator,
        id: Id,
        comptime method: []const u8,
        result: lsp.ResultType(method),
    ) Error!void {
        const Result = lsp.ResultType(method);
        const options = stringify_options;
        lsp.writeResponse(server.out, arena, id, Result, result, options) catch |failure| {
            switch (failure) {
                error.WriteFailed => |write_failed| return write_failed,
                error.OutOfMemory => {
                    try server.refuse(id, code_request_failed, "the answer is too long");
                },
            }
        };
    }

    /// Sends an answer that has no type of its own, as an empty one.
    fn respond_value(server: *Server, id: Id, result: std.json.Value) Error!void {
        const arena = server.request.allocator();
        const options = stringify_options;
        lsp.writeResponse(server.out, arena, id, std.json.Value, result, options) catch |failure| {
            switch (failure) {
                error.WriteFailed => |write_failed| return write_failed,
                error.OutOfMemory => {
                    try server.refuse(id, code_request_failed, "the answer is too long");
                },
            }
        };
    }

    fn initialize(
        server: *Server,
        arena: std.mem.Allocator,
        params: *const types.InitializeParams,
    ) lsp.ResultType("initialize") {
        assert(server.phase == .started);
        if (params.capabilities.general) |general| {
            for (general.positionEncodings orelse &.{}) |encoding| {
                if (encoding == .@"utf-8") server.encoding = .@"utf-8";
            }
        }
        server.learn_editor(&params.capabilities);
        return .{
            .serverInfo = .{ .name = "kreate" },
            .capabilities = .{
                .positionEncoding = switch (server.encoding) {
                    .@"utf-8" => .@"utf-8",
                    .@"utf-16" => .@"utf-16",
                    .@"utf-32" => unreachable,
                },
                .textDocumentSync = .{
                    .text_document_sync_options = .{ .openClose = true, .change = .Full },
                },
                // The first three as Ziggy's own server has them. A space starts a marker, and
                // a quote a path for the host.
                .completionProvider = .{
                    .triggerCharacters = &.{ ".", ":", "=", "@", "(", "#", "\"", " ", "{" },
                    .resolveProvider = true,
                },
                .hoverProvider = .{ .bool = true },
                .definitionProvider = .{ .bool = true },
                .referencesProvider = .{ .bool = true },
                .documentSymbolProvider = .{ .bool = true },
                .workspaceSymbolProvider = .{ .bool = true },
                .codeActionProvider = if (server.takes_actions)
                    .{ .code_action_options = .{ .codeActionKinds = &.{.quickfix} } }
                else
                    null,
                .documentFormattingProvider = .{ .bool = true },
                .renameProvider = if (server.prepares_renames)
                    .{ .rename_options = .{ .prepareProvider = true } }
                else
                    .{ .bool = true },
                .executeCommandProvider = if (server.takes_actions and server.shows_places)
                    .{ .commands = &.{code_actions.show_command} }
                else
                    null,
                .experimental = server.quiet_wish(arena) catch null,
            },
        };
    }

    /// `{"kreate":{"quiet":true}}`: the client is to send `kreate/quiet` once neither a message
    /// nor a file came for a moment (spec §11.5.10), as the server can't wait for it. A client
    /// that isn't asked gets its stories linked at its requests.
    fn quiet_wish(
        server: *const Server,
        arena: std.mem.Allocator,
    ) error{OutOfMemory}!?std.json.Value {
        if (server.stories.host.keeps_time) return null;
        var inner: std.json.ObjectMap = .empty;
        try inner.put(arena, "quiet", .{ .bool = true });
        var outer: std.json.ObjectMap = .empty;
        try outer.put(arena, "kreate", .{ .object = inner });
        return .{ .object = outer };
    }

    fn learn_editor(server: *Server, capabilities: *const types.ClientCapabilities) void {
        if (capabilities.window) |window| {
            server.shows_places = if (window.showDocument) |it| it.support else false;
        }
        if (capabilities.workspace) |workspace| {
            if (workspace.didChangeWatchedFiles) |capability| {
                server.tells_disk_news = capability.dynamicRegistration orelse false;
            }
        }
        const text_document = capabilities.textDocument orelse return;
        if (text_document.codeAction) |capability| {
            server.takes_actions = capability.codeActionLiteralSupport != null;
        }
        if (text_document.hover) |capability| {
            server.takes_markdown = prefers_markdown(capability.contentFormat);
        }
        if (text_document.rename) |capability| {
            server.prepares_renames = capability.prepareSupport orelse false;
        }
        const completion = text_document.completion orelse return;
        const item = completion.completionItem orelse return;
        server.takes_markdown_items = prefers_markdown(item.documentationFormat);
        if (item.insertTextModeSupport) |support| {
            const Mode = types.InsertTextMode;
            server.takes_texts_as_is =
                std.mem.findScalar(Mode, support.valueSet, .asIs) != null;
        }
    }

    fn take(server: *Server, notification: *const Notification, now: Timestamp) Error!void {
        if (notification.* == .exit) {
            server.phase = if (server.phase == .shut_down) .exited else .exited_early;
            return;
        }
        // As the protocol says, nothing but `exit` counts outside the session.
        if (server.phase != .running) return;
        switch (notification.*) {
            .initialized => try disk_news.register(server),
            .other => {},
            .exit => unreachable,
            .@"textDocument/didOpen" => |*params| try server.open(&params.textDocument, now),
            .@"textDocument/didChange" => |*params| try server.change(params, now),
            .@"textDocument/didClose" => |*params| {
                const slot = server.documents.find(params.textDocument.uri) orelse return;
                // The story goes on with the file as it is on the disk.
                server.stories.mark_changed(&server.documents, slot, now);
                try server.close(slot);
            },
            .@"workspace/didChangeWatchedFiles" => |*params| {
                disk_news.take(server, params.changes, now);
            },
            .@"kreate/quiet" => {
                // A server that keeps the time itself didn't ask for it.
                if (server.stories.host.keeps_time) return;
                server.tells_quiet = true;
                try server.settle_all(now);
            },
        }
    }

    fn close(server: *Server, slot: u32) Error!void {
        try ziggy_checks.closing(server, slot);
        server.documents.close(slot);
    }

    /// Reads the open file in `slot` again, whose text changed, and says that its story did.
    fn touch(server: *Server, slot: u32, now: Timestamp) Error!void {
        const stories = &server.stories;
        const documents = &server.documents;
        if (stories.one_too_many(documents, slot)) |oldest| {
            try server.publish(publishing.clear(server, oldest, .all));
            stories.close(oldest);
            try server.publish(publishing.publish_storyless(server));
        }
        const index = stories.use(documents, slot, now) orelse return;
        const story = &stories.stories[index];
        stories.mark_changed(documents, slot, now);
        const path = stories.path_in_story(documents, slot);
        const text = documents.text_of(slot) orelse {
            return server.publish(publishing.publish_too_long(server, index, path));
        };
        if (story_files.kind_of(path) != .script) return;
        server.sink = .init(stories.scratch.diagnostics);
        const entry: Entry = .{ .path = path, .bytes = text };
        story.read_script(&stories.scratch, entry, &server.sink);
        try server.publish(publishing.publish_script(server, index, entry, &server.sink));
    }

    fn open(server: *Server, opened: *const types.TextDocument, now: Timestamp) Error!void {
        const uri = opened.uri;
        const language_id = switch (opened.languageId) {
            .custom_value => |name| name,
            else => |known| @tagName(known),
        };
        const language: Language = Language.of(language_id, uri) orelse {
            return server.say("'{s}' is no file of a story's: '{s}'", .{ uri, language_id });
        };
        if (server.documents.find(uri)) |slot| try server.close(slot);
        const text = opened.text;
        const slot = server.documents.open(uri, language, opened.version, text) catch |failure| {
            return server.say("can't open '{s}': {t}", .{ uri, failure });
        };
        server.stories.settle(&server.documents, slot);
        try server.touch(slot, now);
        ziggy_checks.mark(server, slot);
    }

    fn change(
        server: *Server,
        params: *const types.TextDocument.DidChangeParams,
        now: Timestamp,
    ) Error!void {
        const uri = params.textDocument.uri;
        // One that isn't served, or that there was no room for: `open` said so.
        const slot = server.documents.find(uri) orelse return;
        const changes = params.contentChanges;
        if (changes.len == 0) return;
        // Each is the whole text, so the last one stands.
        switch (changes[changes.len - 1]) {
            .text_document_content_change_whole_document => |whole| {
                server.documents.change(slot, params.textDocument.version, whole.text);
                try server.touch(slot, now);
                ziggy_checks.mark(server, slot);
            },
            .text_document_content_change_partial => {
                try server.say("'{s}' changed in part, but was to be sent whole", .{uri});
            },
        }
    }
};
