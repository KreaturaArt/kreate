//! The `kreate` command (spec §11.4.1): each command a function of its arguments, its
//! output streams and the file system, so a test runs it in process. `main.zig` hands it
//! the process's.
//!
//! A command reads a story's files into an arena the process frees at exit, sizes the link
//! from them and reserves its memory once (`kreate.link`); nothing allocates after that.
//! `watch` runs until it is stopped: it links each save in the memory of the one before.

const std = @import("std");
const assert = std.debug.assert;
const init_module = @import("init.zig");
const check_module = @import("check.zig");
const fmt_module = @import("fmt.zig");
const build_module = @import("build.zig");
const bind_module = @import("bind.zig");
const test_module = @import("test.zig");
const watch_module = @import("watch.zig");
const play_module = @import("play.zig");
const lines_module = @import("lines.zig");
const export_module = @import("export.zig");
const import_module = @import("import.zig");
const preview_module = @import("preview.zig");
const voice_module = @import("voice.zig");
const stats_module = @import("stats.zig");
const learn_module = @import("learn.zig");
const serves_editors = @import("cli_options").serves_editors;
const lsp_module = if (serves_editors) @import("lsp.zig") else struct {};

pub const Context = @import("context.zig").Context;
pub const OpenFile = @import("context.zig").OpenFile;
pub const init = init_module.init;
pub const write_schemas = init_module.write_schemas;
pub const check = check_module.check;
pub const fmt = fmt_module.fmt;
pub const build = build_module.build;
pub const build_story = build_module.build_story;
pub const story_bundle = build_module.story_bundle;
pub const bind = bind_module.bind;
pub const run_tests = test_module.run_tests;
pub const watch = watch_module.watch;
pub const play = play_module.play;
pub const lines = lines_module.lines;
pub const run_export = export_module.run_export;
pub const run_import = import_module.run_import;
pub const preview = preview_module.preview;
pub const voice = voice_module.voice;
pub const stats = stats_module.stats;
pub const learn = learn_module.learn;
/// kreatelings checked, for `kreate learn` and for an editor's tour of it.
pub const tutorial = @import("tutorial.zig");
/// The tutorial's files that this kreate embeds, if it does, for an editor that writes them as
/// `kreate learn --init` does.
pub const tutorial_files = @import("learn_init.zig").files;
/// Writes them into the folder that a writer chose in an editor.
pub const tutorial_init_in = @import("learn_init.zig").init_in;
/// The manifest's lessons, and the views of an editor that a lesson's pointer may name.
pub const lessons = @import("lessons.zig");
/// The language packs of a story on the disk, for a player in an editor.
pub const PackShelf = @import("pack_shelf.zig").Shelf;
/// What `kreate stats` tells.
pub const story_numbers = stats_module;
/// What runs the story tests of one.
pub const TestCover = @import("test_cover.zig").Cover;
pub const TestBench = @import("test_bench.zig").Bench;

/// Exit statuses: a command that found no error, one that found an error in a story, and
/// a command line kreate doesn't take.
pub const Status = enum(u8) { ok = 0, failed = 1, usage = 2 };

const usage =
    \\usage: kreate COMMAND [ARGUMENTS]
    \\
    \\  init DIR                  write the tool files' schemas into the story's folder,
    \\                            and a pre-commit hook that runs 'kreate lines'
    \\  check [DIR] [--notes]     import and link the story, report every error and how many
    \\                            notes there are, such as externs to bind; --notes lists them
    \\  build [DIR] [--strict] [--compress] [-o FILE]
    \\                            check, then write the story with its languages in one file,
    \\                            its bundle (DIR.kreate.bin beside DIR)
    \\  bind --zig [DIR] [--strict] [-o FILE]
    \\                            write the story's Zig bindings, to standard output by default
    \\  test [DIR] [FILES] [--cover]
    \\                            run the story tests, every DIR/tests/*.krtest by default;
    \\                            --cover names each option and cue that none reaches
    \\  fmt [FILES|DIR] [--check] [--stdin]
    \\                            write kreate files in their one layout; --check only names
    \\                            those that would change
    \\  watch [DIR] [--notes]     check after every save, until it is stopped
    \\  lsp [--story-memory MIB]  serve an editor, over standard input and output
    \\  play [DIR] [--start PATH] [--language CODE]
    \\                            play the story in the terminal, with a console
    \\  lines [DIR] [--check] [--merge] [--minor ID]
    \\                            give each text of the story its line ID, for translation
    \\  export CODE [DIR] [--format po|csv|xliff] [-o FILE]
    \\                            write a language's catalog, merged with the story as it is
    \\  import CODE FILE [DIR]    check a translation and merge it into l10n/CODE.po;
    \\                            FILE is PO, or by its name CSV or XLIFF
    \\  import --check [DIR]      check every language's catalog, and say how far each is
    \\  preview CODE [DIR]        write the story with a language's texts in their places, to
    \\                            l10n/preview/CODE, for reading
    \\  voice [DIR] [--language CODE]
    \\                            list the takes that each character's actor records, as
    \\                            CSV files in l10n/voice/CODE
    \\  stats [DIR] [--language CODE]
    \\                            count the words of the story, by character and folder, and
    \\                            how many of them a language has
    \\  learn [DIR] [--list]      the tutorial kreatelings: check its lessons in order, say what
    \\                            the first that isn't solved needs, and check again on a save;
    \\                            --list names each lesson and whether it is solved
    \\  learn --init [DIR]        write the tutorial's lessons into DIR, kreatelings by default
    \\
    \\'lines', 'export', 'import' and 'build' take '--mod MOD', a folder of data files that
    \\replace the story's: then their texts are those that the mod changed.
    \\
;

/// Runs the command `arguments` name, the program's name left out.
pub fn run(context: *const Context, arguments: []const []const u8) Status {
    if (arguments.len == 0) {
        context.err.writeAll(usage) catch {};
        return .usage;
    }
    const command = arguments[0];
    if (std.mem.eql(u8, command, "init")) return init(context, arguments[1..]);
    if (std.mem.eql(u8, command, "check")) return check(context, arguments[1..]);
    if (std.mem.eql(u8, command, "fmt")) return fmt(context, arguments[1..]);
    if (std.mem.eql(u8, command, "build")) return build(context, arguments[1..]);
    if (std.mem.eql(u8, command, "bind")) return bind(context, arguments[1..]);
    if (std.mem.eql(u8, command, "test")) return run_tests(context, arguments[1..]);
    if (std.mem.eql(u8, command, "watch")) return watch(context, arguments[1..]);
    if (std.mem.eql(u8, command, "lsp")) return lsp(context, arguments[1..]);
    if (std.mem.eql(u8, command, "play")) return play(context, arguments[1..]);
    if (std.mem.eql(u8, command, "lines")) return lines(context, arguments[1..]);
    if (std.mem.eql(u8, command, "export")) return run_export(context, arguments[1..]);
    if (std.mem.eql(u8, command, "import")) return run_import(context, arguments[1..]);
    if (std.mem.eql(u8, command, "preview")) return preview(context, arguments[1..]);
    if (std.mem.eql(u8, command, "voice")) return voice(context, arguments[1..]);
    if (std.mem.eql(u8, command, "stats")) return stats(context, arguments[1..]);
    if (std.mem.eql(u8, command, "learn")) return learn(context, arguments[1..]);
    if (std.mem.eql(u8, command, "help") or std.mem.eql(u8, command, "--help")) {
        context.out.writeAll(usage) catch {};
        return .ok;
    }
    context.err.print("kreate: no command '{s}'\n{s}", .{ command, usage }) catch {};
    return .usage;
}

/// The language server, which only kreate's own build has (`-Dlsp`).
fn lsp(context: *const Context, arguments: []const []const u8) Status {
    if (serves_editors) return lsp_module.serve_editor(context, arguments);
    context.err.writeAll("kreate: built without the language server\n") catch {};
    return .failed;
}

test {
    _ = init_module;
    _ = @import("init_test.zig");
    _ = @import("init_hook_test.zig");
    _ = check_module;
    _ = build_module;
    _ = @import("build_mod.zig");
    _ = @import("build_mod_test.zig");
    _ = bind_module;
    _ = @import("bind_data.zig");
    _ = test_module;
    _ = @import("check_test.zig");
    _ = @import("fmt_test.zig");
    _ = @import("build_test.zig");
    _ = @import("bind_test.zig");
    _ = @import("pack_shelf_test.zig");
    _ = @import("krtest_check_test.zig");
    _ = @import("test_test.zig");
    _ = @import("test_cover_test.zig");
    _ = watch_module;
    _ = @import("watch_test.zig");
    _ = play_module;
    _ = @import("play_test.zig");
    _ = @import("play_again_test.zig");
    _ = @import("play_page_test.zig");
    _ = lines_module;
    _ = @import("lines_test.zig");
    _ = export_module;
    _ = @import("export_test.zig");
    _ = import_module;
    _ = @import("import_data_test.zig");
    _ = @import("translate_template_test.zig");
    _ = @import("import_test.zig");
    _ = preview_module;
    _ = @import("preview_test.zig");
    _ = voice_module;
    _ = @import("voice_test.zig");
    _ = stats_module;
    _ = @import("stats_test.zig");
    if (@import("cli_options").reads_xliff) _ = @import("xliff_read_test.zig");
    _ = @import("save_test_test.zig");
    _ = @import("lessons.zig");
    _ = @import("tutorial.zig");
    _ = learn_module;
    _ = @import("learn_test.zig");
    _ = @import("learn_init.zig");
    _ = @import("learn_init_test.zig");
    _ = @import("kreatelings_test.zig");
    if (serves_editors) _ = @import("lsp_test.zig");
}

test "a command line kreate doesn't take says how to use it" {
    var out_buffer: [4096]u8 = undefined;
    var err_buffer: [4096]u8 = undefined;
    var out: std.Io.Writer = .fixed(&out_buffer);
    var err: std.Io.Writer = .fixed(&err_buffer);
    const context: Context = .{
        .io = std.testing.io,
        .arena = std.testing.allocator,
        .gpa = std.testing.allocator,
        .cwd = std.Io.Dir.cwd(),
        .out = &out,
        .err = &err,
    };
    try std.testing.expectEqual(Status.usage, run(&context, &.{}));
    try std.testing.expectEqual(Status.usage, run(&context, &.{"jump"}));
    try std.testing.expectEqual(Status.ok, run(&context, &.{"help"}));
    try std.testing.expectEqualStrings(usage, out.buffered());
    assert(err.buffered().len > 0);
    const said = err.buffered();
    try std.testing.expect(std.mem.indexOf(u8, said, "no command 'jump'") != null);
}
