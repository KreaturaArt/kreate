//! Makes the files that a writer begins with (spec §11.6.9): a story, a script of one, and the
//! schemas of the tool files. It never writes over a file, and says why it made none.

const std = @import("std");
const assert = std.debug.assert;
const cli = @import("kreate_cli");
const lsp_server = @import("lsp_server");
const boundary = @import("../boundary.zig");
const snippets = @import("../snippets.zig");
const path_bytes_max = @import("desk.zig").path_bytes_max;

const Dir = std.Io.Dir;
const Io = std.Io;

const extension = ".krt";
const root_scripts = [_][]const u8{ "story.krt", "story.kreate" };
/// How many folders above a file are looked at for its story's root.
const folders_max = 64;
const name_bytes_max = 255;

const Error = error{Refused};

pub const Maker = struct {
    said_buffer: [path_bytes_max + 1024]u8,
    said_len: u32,
    /// For a new script and its name, or what came of the schemas.
    memory: [4096]u8,

    /// The path of the new script, what came of the schemas, or why nothing was made.
    pub fn said(maker: *const Maker) []const u8 {
        return maker.said_buffer[0..maker.said_len];
    }

    /// Makes what is asked for, in or near the folder or the file at `near`; whether it did.
    pub fn make(
        maker: *Maker,
        io: Io,
        making: boundary.Making,
        near: []const u8,
        name: []const u8,
    ) bool {
        maker.said_len = 0;
        if (!std.fs.path.isAbsolute(near)) {
            maker.say("no folder is open", .{});
            return false;
        }
        (switch (making) {
            .story => maker.make_story(io, near, name),
            .script => maker.make_script(io, near, name),
            .schemas => maker.make_schemas(io, near),
        }) catch |failure| {
            assert(failure == error.Refused);
            assert(maker.said_len > 0);
            return false;
        };
        assert(maker.said_len > 0);
        return true;
    }

    /// Writes the tutorial into the folder that the writer chose, as cli's `init_in` does
    /// (spec §11.6.11); whether it could. What it says is the tutorial's folder, or why not.
    pub fn learn(maker: *Maker, io: Io, chosen: []const u8) bool {
        maker.said_len = 0;
        if (!std.fs.path.isAbsolute(chosen)) {
            maker.say("no folder was chosen", .{});
            return false;
        }
        var arena_state: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
        defer arena_state.deinit();
        var why: Io.Writer = .fixed(&maker.memory);
        const context: cli.Context = .{
            .io = io,
            .arena = arena_state.allocator(),
            .gpa = std.heap.smp_allocator,
            .cwd = .cwd(),
            .out = &why,
            .err = &why,
        };
        const root = cli.tutorial_init_in(&context, chosen) orelse {
            const message = std.mem.trimEnd(u8, why.buffered(), "\n");
            maker.say("{s}", .{std.mem.cutPrefix(u8, message, "kreate: ") orelse message});
            return false;
        };
        maker.say("{s}", .{root});
        assert(maker.said_len > 0);
        return true;
    }

    /// Where the folder chooser for the tutorial begins: the Kreate folder in the writer's
    /// Documents, or else Documents, or else their home; what it says is empty if there is none.
    pub fn suggest(maker: *Maker, io: Io) void {
        maker.said_len = 0;
        const variable = if (@import("builtin").os.tag == .windows) "USERPROFILE" else "HOME";
        const home = std.mem.sliceTo(std.c.getenv(variable) orelse return, 0);
        if (!std.fs.path.isAbsolute(home)) return;
        const candidates = [_][]const []const u8{ &.{ "Documents", "Kreate" }, &.{"Documents"} };
        for (candidates) |names| {
            var buffer: [path_bytes_max]u8 = undefined;
            var writer: Io.Writer = .fixed(&buffer);
            writer.writeAll(home) catch continue;
            for (names) |name| writer.print("{c}{s}", .{ std.fs.path.sep, name }) catch continue;
            const path = writer.buffered();
            const stat = Dir.cwd().statFile(io, path, .{}) catch continue;
            if (stat.kind != .directory) continue;
            return maker.say("{s}", .{path});
        }
        maker.say("{s}", .{home});
    }

    fn make_story(maker: *Maker, io: Io, near: []const u8, name: []const u8) Error!void {
        if (!is_folder_name(name)) return maker.refuse("a folder can't be named '{s}'", .{name});
        if (root_of(io, near)) |root| {
            const message = "'{s}' is a story already, which can't have another in it";
            return maker.refuse(message, .{std.fs.path.basename(root)});
        }
        var folder = Dir.cwd().openDir(io, near, .{}) catch |failure|
            return maker.refuse("the folder can't be opened: {t}", .{failure});
        defer folder.close(io);
        folder.createDir(io, name, .default_dir) catch |failure| return switch (failure) {
            error.PathAlreadyExists => maker.refuse("there is a '{s}' already", .{name}),
            else => maker.refuse("'{s}' can't be made: {t}", .{ name, failure }),
        };
        var story = folder.openDir(io, name, .{}) catch |failure|
            return maker.refuse("'{s}' can't be opened: {t}", .{ name, failure });
        defer story.close(io);
        try maker.write(io, story, root_scripts[0], snippets.story);
        var buffer: [name_bytes_max + 1 + root_scripts[0].len]u8 = undefined;
        const path = std.fmt.bufPrint(&buffer, "{s}/{s}", .{ name, root_scripts[0] }) catch
            unreachable;
        try maker.say_path(near, path);
    }

    /// `name` is seen from the story's root.
    fn make_script(maker: *Maker, io: Io, near: []const u8, name: []const u8) Error!void {
        const path = if (std.mem.endsWith(u8, name, extension))
            name[0 .. name.len - extension.len]
        else
            name;
        try maker.check_path(path);
        const root = root_of(io, near) orelse folder_of(io, near);
        var folder = Dir.cwd().openDir(io, root, .{}) catch |failure|
            return maker.refuse("the story's folder can't be opened: {t}", .{failure});
        defer folder.close(io);
        // An area has its folder's scope, as the folders in it do.
        if (is_there(io, folder, path, .directory)) {
            return maker.refuse("there is a folder '{s}', and an area can't be named as one", .{
                path,
            });
        }
        if (std.fs.path.dirnamePosix(path)) |folders| {
            folder.createDirPath(io, folders) catch |failure|
                return maker.refuse("'{s}' can't be made: {t}", .{ folders, failure });
        }
        var fixed: std.heap.FixedBufferAllocator = .init(&maker.memory);
        const arena = fixed.allocator();
        const file = std.fmt.allocPrint(arena, "{s}" ++ extension, .{path}) catch
            return maker.refuse("the name is too long", .{});
        const text = snippets.script_of(arena, std.fs.path.basenamePosix(path)) catch
            return maker.refuse("the name is too long", .{});
        try maker.write(io, folder, file, text);
        try maker.say_path(root, file);
    }

    /// Whether `path`, without its extension, can be one of a story's script.
    fn check_path(maker: *Maker, path: []const u8) Error!void {
        if (path.len == 0) return maker.refuse("a script has a name", .{});
        if (path.len > name_bytes_max) return maker.refuse("the name is too long", .{});
        var steps = std.mem.splitScalar(u8, path, '/');
        while (steps.next()) |step| {
            const is_truth = std.mem.eql(u8, step, "true") or std.mem.eql(u8, step, "false");
            if (step.len == 0 or is_truth or !lsp_server.is_name(step)) {
                const message = "'{s}' can't name an area or a folder of a story: a name has " ++
                    "letters, digits and '_', begins with no digit, and is no word of kreate's";
                return maker.refuse(message, .{step});
            }
            if (steps.peek() == null) break;
            for ([_][]const u8{ "l10n", "tests" }) |other| {
                if (!std.mem.eql(u8, step, other)) continue;
                return maker.refuse("what is in '{s}' is no part of the story", .{step});
            }
        }
    }

    fn make_schemas(maker: *Maker, io: Io, near: []const u8) Error!void {
        const root = root_of(io, near) orelse
            return maker.refuse("only a story with a 'story.krt' has tool files", .{});
        var folder = Dir.cwd().openDir(io, root, .{}) catch |failure|
            return maker.refuse("the story's folder can't be opened: {t}", .{failure});
        defer folder.close(io);
        var writer: Io.Writer = .fixed(&maker.memory);
        // Writing the schemas takes no memory.
        const context: cli.Context = .{
            .io = io,
            .arena = .failing,
            .gpa = .failing,
            .cwd = folder,
            .out = &writer,
            .err = &writer,
        };
        const has_written = cli.write_schemas(&context, folder, root);
        const lines = std.mem.trimEnd(u8, writer.buffered(), "\n");
        const separator = ", ";
        const text = lines[0..@min(lines.len, maker.said_buffer.len / separator.len)];
        const length = std.mem.replacementSize(u8, text, "\n", separator);
        _ = std.mem.replace(u8, text, "\n", separator, &maker.said_buffer);
        maker.said_len = @intCast(length);
        if (!has_written) return error.Refused;
    }

    fn write(maker: *Maker, io: Io, folder: Dir, path: []const u8, text: []const u8) Error!void {
        assert(text.len > 0);
        folder.writeFile(io, .{
            .sub_path = path,
            .data = text,
            .flags = .{ .exclusive = true },
        }) catch |failure| return switch (failure) {
            error.PathAlreadyExists => maker.refuse("there is a '{s}' already", .{path}),
            else => maker.refuse("'{s}' can't be written: {t}", .{ path, failure }),
        };
    }

    /// Says where the file at `path` in `root` is.
    fn say_path(maker: *Maker, root: []const u8, path: []const u8) Error!void {
        assert(path.len > 0);
        if (root.len + 1 + path.len > path_bytes_max) {
            return maker.refuse("the path is too long", .{});
        }
        const separator = std.fs.path.sep;
        const is_ended = std.fs.path.isSep(root[root.len - 1]);
        maker.say("{s}{s}{s}", .{ root, if (is_ended) "" else &[_]u8{separator}, path });
        const shown = maker.said_buffer[maker.said_len - path.len .. maker.said_len];
        std.mem.replaceScalar(u8, shown, '/', separator);
    }

    fn refuse(maker: *Maker, comptime format: []const u8, arguments: anytype) Error {
        maker.say(format, arguments);
        return error.Refused;
    }

    fn say(maker: *Maker, comptime format: []const u8, arguments: anytype) void {
        var writer: Io.Writer = .fixed(&maker.said_buffer);
        // What is too long is cut.
        writer.print(format, arguments) catch {};
        maker.said_len = @intCast(writer.end);
    }
};

/// The folder nearest to the file or the folder at `near` that a story has as its root.
fn root_of(io: Io, near: []const u8) ?[]const u8 {
    assert(std.fs.path.isAbsolute(near));
    var folder = folder_of(io, near);
    for (0..folders_max) |_| {
        var dir = Dir.cwd().openDir(io, folder, .{}) catch return null;
        defer dir.close(io);
        for (root_scripts) |name| if (is_there(io, dir, name, .file)) return folder;
        folder = std.fs.path.dirname(folder) orelse return null;
    }
    return null;
}

/// `near` itself if it is a folder, or else the one it is in.
fn folder_of(io: Io, near: []const u8) []const u8 {
    if (is_there(io, Dir.cwd(), near, .directory)) return near;
    return std.fs.path.dirname(near) orelse near;
}

fn is_there(io: Io, folder: Dir, path: []const u8, kind: Io.File.Kind) bool {
    const stat = folder.statFile(io, path, .{}) catch return false;
    return stat.kind == kind;
}

/// Whether a folder can have the name on every system.
fn is_folder_name(name: []const u8) bool {
    if (name.len == 0 or name.len > name_bytes_max) return false;
    if (name[0] == '.' or name[0] == ' ') return false;
    if (name[name.len - 1] == '.' or name[name.len - 1] == ' ') return false;
    for (name) |byte| {
        if (byte < ' ' or std.mem.indexOfScalar(u8, "/\\:*?\"<>|", byte) != null) return false;
    }
    return std.unicode.utf8ValidateSlice(name);
}
