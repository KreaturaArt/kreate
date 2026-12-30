//! The language server (spec §11.5): takes an editor's messages one at a time, in order, and
//! writes its answers. It does no input of its own and allocates nothing outside its budget:
//! each message is read and answered in the same memory as the one before.
//!
//! A message it can't read or answer gets an error and is logged, and the server goes on; only
//! an editor that reads no more ends it.

const std = @import("std");
const assert = std.debug.assert;
const lsp = @import("lsp");
const Budget = @import("budget.zig").Budget;
const documents_module = @import("documents.zig");

const types = lsp.types;
const Allocator = std.mem.Allocator;
const Documents = documents_module.Documents;
const ErrorCode = lsp.JsonRPCMessage.Response.Error.Code;
const FixedBufferAllocator = std.heap.FixedBufferAllocator;
const Id = lsp.JsonRPCMessage.ID;
const Language = documents_module.Language;

pub const Error = std.Io.Writer.Error;

/// The requests the server answers, by their methods.
const Request = union(enum) {
    initialize: types.InitializeParams,
    shutdown,
    other: lsp.MethodWithParams,
};

/// The notifications it takes; it passes over any other.
const Notification = union(enum) {
    initialized: types.InitializedParams,
    exit,
    @"textDocument/didOpen": types.TextDocument.DidOpenParams,
    @"textDocument/didChange": types.TextDocument.DidChangeParams,
    @"textDocument/didClose": types.TextDocument.DidCloseParams,
    other: lsp.MethodWithParams,
};

const Message = lsp.Message(Request, Notification, .{});

const code_not_initialized: ErrorCode =
    @fromBackingInt(@backingInt(types.ErrorCodes.ServerNotInitialized));
const code_request_failed: ErrorCode =
    @fromBackingInt(@backingInt(types.LSPErrorCodes.RequestFailed));

/// Left-out fields are written as left out, not as `null`.
const stringify_options: std.json.Stringify.Options = .{ .emit_null_optional_fields = false };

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

pub const Server = struct {
    documents: Documents,
    request: FixedBufferAllocator,
    refusal: []u8,
    /// The answers, for the editor.
    out: *std.Io.Writer,
    /// What the server has to say of itself, for whoever sets an editor up.
    log: *std.Io.Writer,
    phase: Phase = .started,
    /// What the editor counts a line's columns in.
    encoding: lsp.offsets.Encoding = .@"utf-16",

    pub fn init(budget: *const Budget, out: *std.Io.Writer, log: *std.Io.Writer) Server {
        assert(budget.refusal.len > 0);
        return .{
            .documents = .init(budget.documents),
            .request = .init(budget.request),
            .refusal = budget.refusal,
            .out = out,
            .log = log,
        };
    }

    pub fn has_exited(server: *const Server) bool {
        return server.phase == .exited or server.phase == .exited_early;
    }

    /// Takes the message `json`, which holds until this returns.
    pub fn receive(server: *Server, json: []const u8) Error!void {
        assert(!server.has_exited());
        server.request.reset();
        const arena = server.request.allocator();
        const options: std.json.ParseOptions = .{ .ignore_unknown_fields = true };
        const message = Message.parseFromSliceLeaky(arena, json, options) catch |failure|
            return server.refuse_message(json, failure);
        switch (message) {
            .request => |request| try server.answer(arena, request.id, &request.params),
            .notification => |notification| try server.take(&notification.params),
            // The server asks the editor nothing yet.
            .response => {},
        }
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

    fn say(server: *Server, comptime format: []const u8, arguments: anytype) Error!void {
        try server.log.print("kreate lsp: " ++ format ++ "\n", arguments);
        try server.log.flush();
    }

    fn answer(server: *Server, arena: Allocator, id: Id, request: *const Request) Error!void {
        switch (server.phase) {
            .started => if (request.* != .initialize) {
                return server.refuse(id, code_not_initialized, "'initialize' comes first");
            },
            .running => if (request.* == .initialize) {
                return server.refuse(id, .invalid_request, "'initialize' comes once");
            },
            .shut_down => {
                return server.refuse(id, .invalid_request, "only 'exit' follows 'shutdown'");
            },
            .exited, .exited_early => unreachable,
        }
        switch (request.*) {
            .initialize => |*params| {
                try server.respond(arena, id, "initialize", server.initialize(params));
                server.phase = .running;
            },
            .shutdown => {
                try server.respond(arena, id, "shutdown", null);
                server.phase = .shut_down;
            },
            .other => try server.refuse(id, .method_not_found, "the server has no such request"),
        }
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

    fn initialize(
        server: *Server,
        params: *const types.InitializeParams,
    ) lsp.ResultType("initialize") {
        assert(server.phase == .started);
        if (params.capabilities.general) |general| {
            for (general.positionEncodings orelse &.{}) |encoding| {
                if (encoding == .@"utf-8") server.encoding = .@"utf-8";
            }
        }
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
            },
        };
    }

    fn take(server: *Server, notification: *const Notification) Error!void {
        if (notification.* == .exit) {
            server.phase = if (server.phase == .shut_down) .exited else .exited_early;
            return;
        }
        // As the protocol says, nothing but `exit` counts outside the session.
        if (server.phase != .running) return;
        switch (notification.*) {
            .initialized, .other => {},
            .exit => unreachable,
            .@"textDocument/didOpen" => |*params| try server.open(&params.textDocument),
            .@"textDocument/didChange" => |*params| try server.change(params),
            .@"textDocument/didClose" => |*params| {
                const slot = server.documents.find(params.textDocument.uri) orelse return;
                server.documents.close(slot);
            },
        }
    }

    fn open(server: *Server, opened: *const types.TextDocument) Error!void {
        const uri = opened.uri;
        const language_id = switch (opened.languageId) {
            .custom_value => |name| name,
            else => |known| @tagName(known),
        };
        const language: Language = Language.of(language_id, uri) orelse {
            return server.say("'{s}' is no file of a story's: '{s}'", .{ uri, language_id });
        };
        if (server.documents.find(uri)) |slot| {
            server.documents.close(slot);
        }
        const text = opened.text;
        _ = server.documents.open(uri, language, opened.version, text) catch |failure| {
            return server.say("can't open '{s}': {t}", .{ uri, failure });
        };
    }

    fn change(server: *Server, params: *const types.TextDocument.DidChangeParams) Error!void {
        const uri = params.textDocument.uri;
        // One that isn't served, or that there was no room for: `open` said so.
        const slot = server.documents.find(uri) orelse return;
        const changes = params.contentChanges;
        if (changes.len == 0) return;
        // Each is the whole text, so the last one stands.
        switch (changes[changes.len - 1]) {
            .text_document_content_change_whole_document => |whole| {
                server.documents.change(slot, params.textDocument.version, whole.text);
            },
            .text_document_content_change_partial => {
                try server.say("'{s}' changed in part, but was to be sent whole", .{uri});
            },
        }
    }
};
