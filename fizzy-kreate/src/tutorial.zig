//! The tour of Kreate (spec §11.6.11): the tutorial kreatelings of `kreate learn`, in the editor.
//! Nothing is written until the writer starts it and chooses a folder. The tour is on while the
//! open folder is the tutorial's, which the settings remember: opening or making a story leaves
//! it, and *Continue* comes back to it. The service checks the lesson shown as it is typed
//! (service/guide.zig), and the view *Tutorial* says what it asks, what is wrong, a hint, and
//! which part of the editor helps with it.

const std = @import("std");
const assert = std.debug.assert;
const dvui = @import("dvui");
const lucide = @import("icons").tvg.lucide;
const sdk = @import("fizzy_sdk");
const boundary = @import("boundary.zig");
const changes = @import("changes.zig");
const language = @import("language.zig");
const list_view = @import("list_view.zig");
const settings = @import("settings.zig");
const travel = @import("travel.zig");

const Bytes = boundary.Bytes;
const Lesson = boundary.Lesson;
const calls = boundary.calls;

pub const surface_id = "kreate.tutorial";
pub const start_id = "kreate.startTutorial";
pub const continue_id = "kreate.continueTutorial";
/// The menu's: continues, or else starts.
pub const show_id = "kreate.tutorial";
/// For a script, such as the app's test: what the tour shows.
pub const lesson_id = "kreate.tutorialLesson";
pub const next_id = "kreate.nextLesson";

pub const start_title = "Start the kreatelings Tutorial…";
pub const continue_title = "Continue the kreatelings Tutorial";

/// What a folder's lesson has its writer edit.
const root_script = "story.krt";
const manifest_name = "lessons.ziggy";

const Start = sdk.Command.Params(struct {
    folder: sdk.Command.Arg([]const u8, .{
        .description = "The folder for the lessons: an empty one gets them, any other a new " ++
            "kreatelings folder in it. Without it, a folder chooser asks.",
    }) = .init(""),
});

pub fn register(host: *sdk.Host, owner: *sdk.Plugin) !void {
    try host.registerCommand(.{
        .id = start_id,
        .title = start_title,
        .icon = lucide.@"graduation-cap",
        .owner = owner,
        .params = Start.params,
        .runWith = Start.bind(start),
        .isEnabled = has_no_tutorial,
    });
    try host.registerCommand(.{
        .id = continue_id,
        .title = continue_title,
        .icon = lucide.@"graduation-cap",
        .owner = owner,
        .run = continue_tutorial,
        .isEnabled = has_tutorial,
    });
    try host.registerCommand(.{
        .id = show_id,
        .title = "Tutorial",
        .icon = lucide.@"graduation-cap",
        .owner = owner,
        .run = show,
    });
    try host.registerCommand(.{
        .id = next_id,
        .title = "Next Lesson of the Tutorial",
        .icon = lucide.@"arrow-right",
        .owner = owner,
        .run = go_on,
        .isEnabled = is_solved,
    });
    try host.registerCommand(.{
        .id = lesson_id,
        .title = "The Tutorial's Lesson",
        .visibility = .internal,
        .owner = owner,
        .runWith = tell_lesson,
    });
    // Beside Open Folder, on fizzy's first page and in its File menu: only the one that can run.
    for ([_][2][]const u8{ .{ start_id, start_title }, .{ continue_id, continue_title } }) |pair| {
        try host.registerOpenAction(.{
            .id = pair[0],
            .owner = owner,
            .title = pair[1],
            .command = pair[0],
        });
    }
}

// The folder.

/// The remembered tutorial's folder, if it still has the tutorial.
fn remembered() ?[]const u8 {
    const folder = settings.tutorial_folder();
    if (folder.len == 0 or !std.fs.path.isAbsolute(folder)) return null;
    var buffer: [std.fs.max_path_bytes]u8 = undefined;
    const manifest = std.fmt.bufPrint(&buffer, "{s}{c}{s}", .{
        folder,
        std.fs.path.sep,
        manifest_name,
    }) catch return null;
    std.Io.Dir.accessAbsolute(dvui.io, manifest, .{}) catch return null;
    return folder;
}

fn has_tutorial(_: *anyopaque) bool {
    return remembered() != null;
}

fn has_no_tutorial(_: *anyopaque) bool {
    return remembered() == null;
}

/// The tutorial's folder while the tour is on: it is the open folder.
pub fn followed() ?[]const u8 {
    const folder = remembered() orelse return null;
    const open = sdk.host().folder() orelse return null;
    return if (is_same_folder(folder, open)) folder else null;
}

fn is_same_folder(a: []const u8, b: []const u8) bool {
    const separators = "/\\";
    return std.mem.eql(u8, std.mem.trimEnd(u8, a, separators), std.mem.trimEnd(u8, b, separators));
}

// Starting and coming back.

fn start(_: *anyopaque, args: Start.Args, call: *sdk.Command.Call) anyerror!void {
    const folder = std.mem.trim(u8, args.folder, " \t");
    if (folder.len > 0) {
        if (!std.fs.path.isAbsolute(folder)) return call.fail("the folder's path is absolute", .{});
        return write_into(folder);
    }
    var suggested: Bytes = .empty;
    calls.kreate_service_suggest(&suggested);
    const host = sdk.host();
    const begins = suggested.slice();
    host.showOpenFolderDialog(chosen_folder, if (begins.len > 0) begins else null);
}

fn chosen_folder(paths: ?[][:0]const u8) void {
    const chosen = paths orelse return;
    if (chosen.len == 0) return;
    write_into(chosen[0]);
}

/// Writes the lessons where the writer chose, and opens them.
fn write_into(chosen: []const u8) void {
    var said: Bytes = .empty;
    if (!calls.kreate_service_learn(.of(chosen), &said)) return changes.tell(said.slice());
    settings.set_tutorial_folder(said.slice());
    open_tour();
}

/// Answers with the lesson that the tour shows: its number from 1, the tour's folder, whether it
/// is solved, and which lesson is the first that isn't.
fn tell_lesson(_: *anyopaque, call: *sdk.Command.Call) anyerror!void {
    const lesson = &tour.lesson;
    const is_shown = followed() != null and lesson.count > 0;
    try call.returns(.{
        .folder = if (is_shown) lesson.root.slice() else "",
        .number = if (is_shown) lesson.index + 1 else 0,
        .count = lesson.count,
        .title = if (is_shown) lesson.title.slice() else "",
        .script = if (is_shown) lesson.script.slice() else "",
        .state = if (is_shown) @tagName(lesson.state) else "none",
        .unsolved = if (is_shown) lesson.unsolved + 1 else 0,
    });
}

fn go_on(_: *anyopaque) anyerror!void {
    if (is_solved(undefined)) next_lesson();
}

/// Whether the lesson shown is solved, with one after it.
fn is_solved(_: *anyopaque) bool {
    return followed() != null and tour.lesson.state == .solved;
}

fn continue_tutorial(_: *anyopaque) anyerror!void {
    if (remembered() == null) return;
    open_tour();
}

fn show(state: *anyopaque) anyerror!void {
    if (followed() != null) {
        _ = sdk.host().revealSurface(surface_id);
        return;
    }
    if (remembered() != null) return continue_tutorial(state);
    try sdk.host().runCommand(start_id);
}

/// Opens the tutorial's folder, the view, and then the first lesson that isn't solved.
fn open_tour() void {
    const folder = remembered() orelse return;
    const host = sdk.host();
    if (followed() == null) {
        // fizzy says itself why it can't.
        host.setProjectFolder(folder) catch return;
    }
    _ = host.revealSurface(surface_id);
    tour.asked = 0;
    tour.opens_lesson = true;
}

// What the service is told, and what it says.

const Tour = struct {
    lesson: Lesson = .empty,
    /// The lesson shown, from 1; 0 for the first that isn't solved.
    asked: u32 = 0,
    /// What the service was told last: whether it follows, and which lesson.
    told_hash: u64 = 0,
    told_asked: u32 = 0,
    /// The lesson's script is to be opened once the service says which it is.
    opens_lesson: bool = false,
    /// Of the lesson whose hint is shown.
    hint_shown: ?u32 = null,
};

var tour: Tour = .{};

/// At the top of each frame: tells the service what to follow, and takes what it found.
pub fn follow() void {
    const folder = followed() orelse "";
    if (folder.len > 0 and !language.is_running() and !language.start()) return;
    if (!language.is_running()) return;
    const hash = boundary.hash_of(folder);
    if (hash != tour.told_hash or tour.asked != tour.told_asked) {
        tour.told_hash = hash;
        tour.told_asked = tour.asked;
        const words: Bytes = .of(folder);
        const order: boundary.Play = .{ .order = .guide, .words = words, .number = tour.asked };
        calls.kreate_service_play(&order);
    }
    if (calls.kreate_service_lesson(&tour.lesson) != .found) return;
    dvui.refresh(null, @src(), null);
    const lesson = &tour.lesson;
    if (lesson.state == .none or lesson.state == .broken) return;
    // What the writer looks at stays, solved or not, until they go on.
    if (tour.asked == 0 and lesson.state != .done) tour.asked = lesson.index + 1;
    if (tour.opens_lesson) {
        tour.opens_lesson = false;
        open_script(lesson);
    }
}

fn open_script(lesson: *const Lesson) void {
    assert(lesson.script.len > 0);
    travel.go_to(&.{ .path = lesson.script.slice(), .line = 0, .column = 0 });
}

fn next_lesson() void {
    tour.asked = 0;
    tour.opens_lesson = true;
    tour.hint_shown = null;
}

pub const draw_tutorial = @import("tutorial_view.zig").draw;

/// For the view: what it shows, and what its buttons do.
pub const view = struct {
    pub fn lesson() *const Lesson {
        return &tour.lesson;
    }

    pub fn is_hint_shown() bool {
        return tour.hint_shown == tour.lesson.index;
    }

    pub fn show_hint() void {
        tour.hint_shown = tour.lesson.index;
    }

    pub const go_on = next_lesson;

    /// Opens the solution beside the lesson.
    pub fn compare() void {
        const shown = &tour.lesson;
        const is_folder = !std.mem.eql(u8, shown.script.slice(), shown.path.slice());
        var buffer: [std.fs.max_path_bytes]u8 = undefined;
        const solution = if (is_folder)
            std.fmt.bufPrint(&buffer, "{s}{c}{s}", .{
                shown.solution.slice(),
                std.fs.path.sep,
                root_script,
            }) catch return
        else
            shown.solution.slice();
        _ = sdk.host().revealPosition(solution, 0, 0, true) catch false;
    }

    pub fn open_lesson() void {
        open_script(&tour.lesson);
    }

    pub fn start_or_continue() void {
        const host = sdk.host();
        const id = if (remembered() != null) continue_id else start_id;
        host.runCommand(id) catch {};
    }

    pub fn can_continue() bool {
        return remembered() != null;
    }
};
