//! The pre-commit hook of `kreate init` (init_hook.zig) in real git repositories: where it is
//! written and where not, and what it does at a commit, with a `kreate` that only writes down
//! how it was called.

const builtin = @import("builtin");
const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const compiler = @import("compiler");
const cli = @import("root.zig");

const Map = std.process.Environ.Map;

const catalog = compiler.catalog;
const line_lock = compiler.line_lock;

/// The environment for git in a test: no settings of the user's, and no repository above the
/// temporary folders, which lie in kreate's own.
pub fn environment(arena: std.mem.Allocator) !Map {
    var map: Map = .init(arena);
    const cache = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, ".zig-cache/tmp", arena);
    assert(std.fs.path.isAbsolute(cache));
    try map.put("GIT_CEILING_DIRECTORIES", cache);
    try map.put("GIT_CONFIG_GLOBAL", "/dev/null");
    try map.put("GIT_CONFIG_NOSYSTEM", "1");
    for ([_][]const u8{ "GIT_AUTHOR_NAME", "GIT_COMMITTER_NAME" }) |name| {
        try map.put(name, "Test");
    }
    for ([_][]const u8{ "GIT_AUTHOR_EMAIL", "GIT_COMMITTER_EMAIL" }) |name| {
        try map.put(name, "test@example.org");
    }
    var parent = try testing.environ.createMap(arena);
    try map.put("PATH", parent.get("PATH") orelse "");
    return map;
}

/// A new repository in a temporary folder.
const Repository = struct {
    temporary: testing.TmpDir,
    arena_state: std.heap.ArenaAllocator,
    environ_map: Map,

    fn init(repository: *Repository) !void {
        // Git's hooks need a shell, which Windows has only within git.
        if (builtin.os.tag == .windows) return error.SkipZigTest;
        repository.temporary = testing.tmpDir(.{});
        errdefer repository.temporary.cleanup();
        repository.arena_state = .init(testing.allocator);
        errdefer repository.arena_state.deinit();
        repository.environ_map = try environment(repository.arena_state.allocator());
        try repository.git(&.{ "init", "-q", "." });
    }

    fn deinit(repository: *Repository) void {
        repository.temporary.cleanup();
        repository.arena_state.deinit();
    }

    fn write(repository: *Repository, path: []const u8, bytes: []const u8) !void {
        const dir = repository.temporary.dir;
        if (std.fs.path.dirnamePosix(path)) |parent| try dir.createDirPath(testing.io, parent);
        try dir.writeFile(testing.io, .{
            .sub_path = path,
            .data = bytes,
            .flags = .{ .permissions = .executable_file },
        });
    }

    fn read(repository: *Repository, path: []const u8) ![]const u8 {
        const arena = repository.arena_state.allocator();
        return repository.temporary.dir.readFileAlloc(testing.io, path, arena, .unlimited);
    }

    fn run_git(
        repository: *Repository,
        arguments: []const []const u8,
    ) !std.process.RunResult {
        const arena = repository.arena_state.allocator();
        const command = try std.mem.concat(arena, []const u8, &.{ &.{"git"}, arguments });
        return std.process.run(arena, testing.io, .{
            .argv = command,
            .cwd = .{ .dir = repository.temporary.dir },
            .environ_map = &repository.environ_map,
        }) catch |failure| switch (failure) {
            error.FileNotFound => error.SkipZigTest, // No git here.
            else => failure,
        };
    }

    fn git(repository: *Repository, arguments: []const []const u8) !void {
        const result = try repository.run_git(arguments);
        errdefer std.debug.print("{s}{s}", .{ result.stdout, result.stderr });
        try testing.expect(result.term.success());
    }

    /// The files of the last commit.
    fn committed(repository: *Repository) ![]const u8 {
        const result = try repository.run_git(&.{ "show", "--format=", "--name-only" });
        try testing.expect(result.term.success());
        return result.stdout;
    }

    /// What `kreate init STORY` says after the schemas.
    fn init_story(repository: *Repository, story: []const u8) ![]const u8 {
        const arena = repository.arena_state.allocator();
        var out: std.Io.Writer.Allocating = .init(arena);
        var err: std.Io.Writer.Allocating = .init(arena);
        const context: cli.Context = .{
            .io = testing.io,
            .arena = arena,
            .gpa = testing.allocator,
            .cwd = repository.temporary.dir,
            .out = &out.writer,
            .err = &err.writer,
            .environ_map = &repository.environ_map,
        };
        try testing.expectEqual(.ok, cli.run(&context, &.{ "init", story }));
        try testing.expectEqualStrings("", err.written());
        const last = std.mem.indexOf(u8, out.written(), "snippets.ziggy-schema").?;
        return std.mem.trimStart(u8, std.mem.cutScalar(u8, out.written()[last..], '\n').?[1], "\n");
    }
};

const hook_path = ".git/hooks/pre-commit";

test "kreate init: the pre-commit hook, and one that is there already" {
    var repository: Repository = undefined;
    try repository.init();
    defer repository.deinit();
    try repository.write("story/story.krt", "");
    try testing.expectEqualStrings(
        "wrote .git/hooks/pre-commit\n",
        try repository.init_story("story"),
    );
    const hook = try repository.read(hook_path);
    try testing.expect(std.mem.indexOf(u8, hook, "\nstory='./story'\n") != null);
    try testing.expectEqualStrings(
        "kept .git/hooks/pre-commit: it is there already\n",
        try repository.init_story("story"),
    );
    try testing.expectEqualStrings(hook, try repository.read(hook_path));

    const own = "#!/bin/sh\nexit 0\n";
    try repository.write(hook_path, own);
    try testing.expectEqualStrings(
        "kept .git/hooks/pre-commit: it is there already; have it run 'kreate lines'\n",
        try repository.init_story("story"),
    );
    try testing.expectEqualStrings(own, try repository.read(hook_path));
}

test "kreate init: git's hooks elsewhere, in the repository and outside it" {
    var repository: Repository = undefined;
    try repository.init();
    defer repository.deinit();
    try repository.write("story/story.krt", "");
    try repository.git(&.{ "config", "core.hooksPath", "/kreate-hooks" });
    try testing.expectEqualStrings(
        "no pre-commit hook: git's hooks are outside the repository, in '/kreate-hooks'\n",
        try repository.init_story("story"),
    );
    try repository.git(&.{ "config", "core.hooksPath", "tools/hooks" });
    // The story's folder is the repository's own.
    try testing.expectEqualStrings(
        "wrote tools/hooks/pre-commit\n",
        try repository.init_story("."),
    );
    const hook = try repository.read("tools/hooks/pre-commit");
    try testing.expect(std.mem.indexOf(u8, hook, "\nstory='./'\n") != null);
}

/// Stands in for kreate: writes its arguments down, and the lines' files, unless `fails` is there.
const kreate_script =
    \\#!/bin/sh
    \\echo "$@" >> calls
    \\[ -e fails ] && exit 1
    \\mkdir -p "$2/l10n"
    \\cat calls > "$2/l10n/lines.ziggy"
    \\echo schema > "$2/l10n/lines.ziggy-schema"
    \\echo template > "$2/l10n/story.pot"
    \\
;

test "kreate init: the hook runs at a commit that touches the story, and stops a bad one" {
    var repository: Repository = undefined;
    try repository.init();
    defer repository.deinit();
    const arena = repository.arena_state.allocator();
    const story = "wren's *tale";
    const script = story ++ "/story.krt";
    try repository.write(script, "one\n");
    try repository.write("other", "one\n");
    try testing.expectEqualStrings(
        "wrote .git/hooks/pre-commit\n",
        try repository.init_story(story),
    );
    const path = repository.environ_map.get("PATH").?;
    try repository.write("bin/kreate", kreate_script);
    const bin = try repository.temporary.dir.realPathFileAlloc(testing.io, "bin", arena);
    const path_with_bin = try std.fmt.allocPrint(arena, "{s}:{s}", .{ bin, path });
    try repository.environ_map.put("PATH", path_with_bin);

    // A commit beside the story.
    try repository.git(&.{ "add", "other" });
    try repository.git(&.{ "commit", "-qm", "other" });
    try testing.expectError(error.FileNotFound, repository.read("calls"));

    try repository.git(&.{ "--literal-pathspecs", "add", script });
    try repository.git(&.{ "commit", "-qm", "story" });
    try testing.expectEqualStrings("lines ./" ++ story ++ "\n", try repository.read("calls"));
    try testing.expectEqualStrings(
        story ++ "/" ++ line_lock.path ++ "\n" ++
            story ++ "/" ++ line_lock.schema_path ++ "\n" ++
            story ++ "/" ++ catalog.template_path ++ "\n" ++ script ++ "\n",
        try repository.committed(),
    );

    // A story that doesn't link isn't committed.
    try repository.write("fails", "");
    try repository.write(script, "two\n");
    const refused = try repository.run_git(&.{ "commit", "-qam", "bad" });
    try testing.expect(!refused.term.success());
    try testing.expectEqualStrings(
        "nothing is committed; 'git commit --no-verify' commits without the check\n",
        refused.stderr,
    );
}
