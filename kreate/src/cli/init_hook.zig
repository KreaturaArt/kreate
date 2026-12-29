//! The pre-commit hook `kreate init` writes (spec §11.4.1): it runs `kreate lines` before a
//! commit that touches the story, and commits the lock file and story.pot with it. Git says
//! where hooks are. A hook that is there already stays, and one outside the repository, which
//! every other repository of the user's would run too, is not written. A story in no
//! repository has none.

const std = @import("std");
const assert = std.debug.assert;
const Context = @import("context.zig").Context;
const compiler = @import("compiler");

const catalog = compiler.catalog;
const line_lock = compiler.line_lock;

const hook_name = "pre-commit";
/// Of git's answer, four paths, and of its error.
const answer_bytes_max = 64 * 1024;
/// Of a hook that is there already, to look for `kreate lines` in it.
const hook_bytes_max = 1024 * 1024;

const Error = error{Failed} || std.mem.Allocator.Error;

/// Where git keeps the story's repository. The paths are absolute, but for `prefix`.
const Repository = struct {
    /// The working tree.
    top: []const u8,
    /// The story's folder in the working tree, with a slash at its end; empty for `top`.
    prefix: []const u8,
    /// The `.git` folder that all working trees share.
    common: []const u8,
    hooks: []const u8,
};

/// Writes the hook for the story in `folder`, or says why there is none; false when it can't
/// be written.
pub fn write(context: *const Context, folder: std.Io.Dir) std.mem.Allocator.Error!bool {
    const repository = try find_repository(context, folder) orelse return true;
    assert(repository.top.len > 0);
    if (!is_within(repository.hooks, repository.top) and
        !is_within(repository.hooks, repository.common))
    {
        context.out.print(
            "no {s} hook: git's hooks are outside the repository, in '{s}'\n",
            .{ hook_name, repository.hooks },
        ) catch {};
        return true;
    }
    write_hook(context, &repository) catch |failure| switch (failure) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Failed => return false,
    };
    return true;
}

/// What git says of `folder`; null, once the reason is told, without git or a repository.
fn find_repository(
    context: *const Context,
    folder: std.Io.Dir,
) std.mem.Allocator.Error!?Repository {
    const result = std.process.run(context.arena, context.io, .{
        .argv = &.{
            "git",             "rev-parse",     "--path-format=absolute",
            "--show-toplevel", "--show-prefix", "--git-common-dir",
            "--git-path",      "hooks",
        },
        .cwd = .{ .dir = folder },
        .environ_map = context.environ_map,
        .stdout_limit = .limited(answer_bytes_max),
        .stderr_limit = .limited(answer_bytes_max),
    }) catch |failure| switch (failure) {
        error.OutOfMemory => return error.OutOfMemory,
        error.FileNotFound => return no_repository(context, "there is no git on the PATH"),
        else => return no_repository(context, @errorName(failure)),
    };
    if (!result.term.success()) {
        const line = std.mem.sliceTo(result.stderr, '\n');
        return no_repository(context, if (line.len == 0) "git failed" else line);
    }
    var paths = std.mem.splitScalar(u8, result.stdout, '\n');
    const repository: Repository = .{
        .top = paths.first(),
        .prefix = paths.next() orelse "",
        .common = paths.next() orelse "",
        .hooks = paths.next() orelse "",
    };
    // A path with a line break in it, or a git that knows less.
    const is_whole = repository.top.len > 0 and repository.common.len > 0 and
        repository.hooks.len > 0 and paths.rest().len == 0;
    if (!is_whole) return no_repository(context, "git's answer isn't understood");
    assert(repository.prefix.len == 0 or std.mem.endsWith(u8, repository.prefix, "/"));
    return repository;
}

fn no_repository(context: *const Context, reason: []const u8) ?Repository {
    assert(reason.len > 0);
    context.out.print("no {s} hook: {s}\n", .{ hook_name, reason }) catch {};
    return null;
}

fn is_within(path: []const u8, folder: []const u8) bool {
    assert(folder.len > 0);
    if (!std.mem.startsWith(u8, path, folder)) return false;
    return path.len > folder.len and (path[folder.len] == '/' or folder[folder.len - 1] == '/');
}

fn write_hook(context: *const Context, repository: *const Repository) Error!void {
    const arena = context.arena;
    const io = context.io;
    const path = try std.fmt.allocPrint(arena, "{s}/{s}", .{ repository.hooks, hook_name });
    const shown = if (is_within(path, repository.top))
        std.mem.trimStart(u8, path[repository.top.len..], "/")
    else
        path;
    const cwd = context.cwd;
    cwd.createDirPath(io, repository.hooks) catch |failure| return failed(context, shown, failure);
    cwd.writeFile(io, .{
        .sub_path = path,
        .data = try script(arena, repository.prefix),
        .flags = .{ .exclusive = true, .permissions = .executable_file },
    }) catch |failure| switch (failure) {
        error.PathAlreadyExists => return tell_kept(context, path, shown),
        else => return failed(context, shown, failure),
    };
    context.out.print("wrote {s}\n", .{shown}) catch {};
}

/// Says that the hook in `path` stays, and what it lacks unless it seems to have it.
fn tell_kept(context: *const Context, path: []const u8, shown: []const u8) Error!void {
    assert(shown.len > 0);
    const limit: std.Io.Limit = .limited(hook_bytes_max);
    const hook = context.cwd.readFileAlloc(context.io, path, context.arena, limit) catch |failure|
        switch (failure) {
            error.OutOfMemory => return error.OutOfMemory,
            // A program, perhaps: nothing is known of it.
            else => "",
        };
    const has_lines = std.mem.indexOf(u8, hook, "kreate lines") != null;
    const advice = if (has_lines) "" else "; have it run 'kreate lines'";
    context.out.print("kept {s}: it is there already{s}\n", .{ shown, advice }) catch {};
}

fn failed(context: *const Context, path: []const u8, failure: anyerror) error{Failed} {
    assert(path.len > 0);
    context.err.print("kreate: can't write '{s}': {t}\n", .{ path, failure }) catch {};
    return error.Failed;
}

/// The hook of the story in `prefix`. Git runs it in the working tree's top folder.
fn script(arena: std.mem.Allocator, prefix: []const u8) std.mem.Allocator.Error![]const u8 {
    var text: std.Io.Writer.Allocating = .init(arena);
    write_script(&text.writer, prefix) catch return error.OutOfMemory;
    assert(std.mem.startsWith(u8, text.written(), "#!/bin/sh\n"));
    return text.written();
}

fn write_script(out: *std.Io.Writer, prefix: []const u8) std.Io.Writer.Error!void {
    try out.writeAll(script_start);
    // Quoted for the shell, and never taken for an option.
    try out.writeAll("story='./");
    for (std.mem.trimEnd(u8, prefix, "/")) |byte| {
        if (byte == '\'') try out.writeAll("'\\''") else try out.writeByte(byte);
    }
    try out.writeAll("'\n");
    try out.writeAll(script_end);
}

const script_start =
    \\#!/bin/sh
    \\# Written by `kreate init`: gives the story's new and changed texts their line IDs before
    \\# they are committed, and commits the files that hold them too. It reads the files as they are
    \\# in the working tree, so texts that aren't staged yet get their IDs too.
    \\
;

const script_end =
    \\git --literal-pathspecs diff --cached --quiet -- "$story" && exit 0
    \\if ! command -v kreate >/dev/null 2>&1; then
    \\    echo "kreate isn't on the PATH: the story's texts get no line IDs" >&2
    \\elif kreate lines "$story" >&2; then
    \\    git --literal-pathspecs add -- \
    \\
++ "        \"$story/" ++ line_lock.path ++ "\" \"$story/" ++ line_lock.schema_path ++
    "\" \\\n        \"$story/" ++ catalog.template_path ++
    \\" && exit 0
    \\fi
    \\echo "nothing is committed; 'git commit --no-verify' commits without the check" >&2
    \\exit 1
    \\
;
