//! What the plugin and its service hand each other. The service is compiled by itself, with
//! every check on (build.zig), so only C's calls and layouts go between the two. The plugin
//! calls the service on fizzy's own thread, one call at a time.

const std = @import("std");
const assert = std.debug.assert;

pub const Bytes = extern struct {
    first: [*]const u8,
    len: u64,

    pub const empty: Bytes = .of("");

    pub fn of(bytes: []const u8) Bytes {
        return .{ .first = bytes.ptr, .len = bytes.len };
    }

    pub fn slice(bytes: Bytes) []const u8 {
        return bytes.first[0..@intCast(bytes.len)];
    }
};

/// What the service calls in the plugin. Each may come from a thread of the service's.
pub const Host = extern struct {
    /// Has fizzy draw a frame, in which it asks again.
    wake: *const fn () callconv(.c) void,
    /// Takes a line for fizzy's log.
    log: *const fn (line: Bytes) callconv(.c) void,
    /// Ends fizzy, with its own report of the crash.
    panic: *const fn (message: Bytes, address: u64) callconv(.c) noreturn,
};

/// A place in an open file, whose text is `text` right now.
pub const Place = extern struct {
    path: Bytes,
    text: Bytes,
    offset: u64,
};

pub const State = enum(u8) {
    /// Not known yet: `Host.wake` is called once it is.
    pending,
    /// There is nothing to say.
    nothing,
    found,
};

/// Where a definition is: its byte column in its line, both from 0.
pub const Location = extern struct {
    path: Bytes = .empty,
    line: u32 = 0,
    column: u32 = 0,
};

/// What a completion inserts, by which fizzy chooses its icon.
pub const ItemKind = enum(u8) { function, variable, field, type, folder, keyword, value, other };

/// One thing that may stand at a place, instead of the text's bytes from `start` to `end`.
pub const Item = extern struct {
    label: Bytes,
    /// What goes in: the label, or a snippet's lines.
    text: Bytes,
    detail: Bytes,
    /// What it means, in Markdown.
    documentation: Bytes,
    start: u32,
    end: u32,
    kind: ItemKind,
};

pub const Items = extern struct {
    first: [*]const Item,
    len: u64,

    pub const empty: Items = .{ .first = &.{}, .len = 0 };

    pub fn slice(items: Items) []const Item {
        return items.first[0..@intCast(items.len)];
    }
};

/// What a row of a list is about, by which the plugin chooses how it looks.
pub const RowKind = enum(u8) {
    /// Of the story's problems.
    failure,
    information,
    todo,
    /// What is declared.
    area,
    cue,
    function,
    variable,
    type,
    value,
    constant,
    field,
    /// Found by going anywhere.
    file,
    text,
    /// Of what a game can send.
    level,
    event,
    /// Of what the writer watches.
    watch,
    add,
    /// A story test, by what came of it.
    test_unrun,
    test_waiting,
    test_passed,
    test_failed,
    /// A cue or an option that no story test reaches.
    missed,
    /// Of the story's numbers: the head of a table, and who speaks.
    heading,
    speaker,
    folder,
};

/// A row of a list, which stands for a place in a file.
pub const Row = extern struct {
    path: Bytes = .empty,
    /// A byte column in a line, both from 0.
    line: u32 = 0,
    column: u32 = 0,
    /// What it says: a message, a name, a line of the file.
    text: Bytes = .empty,
    /// A problem's kind, such as `unknown_name`.
    code: Bytes = .empty,
    /// What can be done about a problem, each with a newline after it.
    fixes: Bytes = .empty,
    kind: RowKind = .text,
    /// How far within the rows before it.
    depth: u8 = 0,
    /// A test that ran before the story or the test changed.
    is_old: bool = false,
};

/// The memory of a list, with the bytes that its rows point to.
pub const rows_bytes_max: u32 = 2 * 1024 * 1024;
/// More rows than it can have.
pub const rows_max: u32 = rows_bytes_max / @sizeOf(Row);

pub const Rows = extern struct {
    first: [*]const Row = &.{},
    len: u64 = 0,

    pub const empty: Rows = .{};

    pub fn slice(rows: Rows) []const Row {
        return rows.first[0..@intCast(rows.len)];
    }
};

/// A file with the text it is to have. `hash` is the one of the text that was changed.
pub const FileText = extern struct { path: Bytes, text: Bytes, hash: u64 };

pub const FileTexts = extern struct {
    first: [*]const FileText = &.{},
    len: u64 = 0,

    pub fn slice(files: FileTexts) []const FileText {
        return files.first[0..@intCast(files.len)];
    }
};

/// A piece of script that the story itself lists (spec §3.7.5).
pub const Snippet = extern struct {
    title: Bytes,
    /// Empty for one that stands by itself.
    group: Bytes = .empty,
    text: Bytes,
};

pub const Snippets = extern struct {
    first: [*]const Snippet = &.{},
    len: u64 = 0,

    pub fn slice(snippets: Snippets) []const Snippet {
        return snippets.first[0..@intCast(snippets.len)];
    }
};

/// The hash of a file's text.
pub fn hash_of(text: []const u8) u64 {
    return std.hash.Wyhash.hash(0, text);
}

/// A search or a change that the service works at while fizzy goes on.
pub const Errand = enum(u8) {
    /// What a file declares, as a tree.
    outline,
    /// Where what stands at a place is named.
    references,
    /// Files, declarations and lines that have the words.
    search,
    /// What stands at a place gets the words as its name.
    rename,
    /// A problem's fix, whose title is the words.
    fix,
    /// The snippets of the story that a file is of.
    snippets,
    /// Writes the bundle of the story that a file is of, as `kreate build` does, and as its
    /// `--strict` does if there are words.
    build,
};

/// What came of an errand: rows, files to change, snippets, or nothing and why. Of a build, a row
/// for the file it wrote, and in the message what there is to say, a line each.
pub const Found = extern struct {
    rows: Rows = .empty,
    files: FileTexts = .{},
    snippets: Snippets = .{},
    /// Why there is nothing, or what else is to be done.
    message: Bytes = .empty,

    pub const empty: Found = .{};
};

/// New files for the writer.
pub const Making = enum(u8) {
    /// A folder with a story that plays at once.
    story,
    /// A script that begins with an area named after it. The name may begin with folders.
    script,
    /// The schemas of the tool files, as `kreate init` writes them.
    schemas,
};

/// What the player is told.
pub const Order = enum(u8) {
    /// Plays the story of the open file at the path in the words, from its start, unless it
    /// plays that one already. A story test's story needs no open file.
    open,
    /// Begins anew, where the session began.
    restart,
    /// Goes back to where `number` turns were done.
    back_to,
    /// Picks the option `number` of the menu that waits, from 1.
    pick,
    /// Does a command of the console (spec §11.4.3).
    command,
    /// Begins anew with the commands in the words, a line each.
    begin,
    /// Begins anew with what stands in the file at the path in the words, at the line `number`,
    /// from 0: an answer line's event, or an area.
    begin_at,
    /// Begins anew with the commands of a story test in the words, a line each, as far as they can
    /// be done. The seed and the language that it begins with are the session's.
    begin_test,
    /// Plays the session again in the language whose code is the words.
    speak,
    /// Plays the session again with `number` as its seed.
    seed,
    /// Watches the expressions in the words, a line each, in the place of those before, for as
    /// long as the story is open. They stand below each turn unless `number` is 0.
    watch,
    /// Forgets the story.
    close,
    /// Runs the story test at the path in the words, or all of the story's for no words.
    run_tests,
    /// Runs them all after each change too, or no longer if `number` is 0.
    run_tests_always,
    /// Counts the story's words, and those of the folder in the words, if there is one, now and
    /// after each change, or no longer if `number` is 0.
    count,
    /// Follows the tutorial in the folder that is the words, for the tour (spec §11.6.11), with
    /// lesson `number` shown, from 1, or the first that isn't solved for 0; or no longer for no
    /// words.
    guide,

    /// Whether it is about the story's tests, and not what plays.
    pub fn is_of_tests(order: Order) bool {
        return order == .run_tests or order == .run_tests_always;
    }

    /// How long its words may be.
    pub fn words_max(order: Order) u32 {
        return if (order == .begin_test) opening_bytes_max else words_bytes_max;
    }
};

pub const Play = extern struct {
    words: Bytes = .empty,
    /// The scene that the writer saw, for `back_to` and `pick`: of any other, the number may
    /// mean something else, and nothing is done.
    seen: u64 = 0,
    number: u32 = 0,
    order: Order,
};

/// What a row of the player's is.
pub const PlayKind = enum(u8) {
    /// The option that was picked, and another command that moved the run.
    pick,
    turn,
    /// A command that set something.
    setting,
    line,
    /// A line beside the run.
    bark,
    /// What the host was called for, and what the run waits on.
    call,
    wait,
    ended,
    /// A run found nothing left in the area that the text names.
    ran_out,
    /// What there is to say of a command.
    remark,
    /// What a command answers that plays nothing, such as `print`.
    answer,
    /// The value of an expression that is watched, which is the name.
    watch,
    /// An option of the menu that waits, and one that can't be had.
    option,
    option_greyed,

    pub fn is_turn(kind: PlayKind) bool {
        return kind == .pick or kind == .turn;
    }
};

/// Letters of a line that are said with stress, or in a style, which is named.
pub const Span = extern struct { start: u32, end: u32, style: Bytes };

pub const Spans = extern struct {
    first: [*]const Span = &.{},
    len: u64 = 0,

    pub fn slice(spans: Spans) []const Span {
        return spans.first[0..@intCast(spans.len)];
    }
};

pub const PlayRow = extern struct {
    text: Bytes = .empty,
    /// Who speaks, as the story shows it.
    name: Bytes = .empty,
    tone: Bytes = .empty,
    /// Each with a newline after it.
    tags: Bytes = .empty,
    spans: Spans = .{},
    /// Where it is written, as in `Row`; an empty path for what stands nowhere.
    path: Bytes = .empty,
    line: u32 = 0,
    column: u32 = 0,
    /// How many turns were done before it.
    turns_before: u32 = 0,
    kind: PlayKind = .line,
    /// The next line continues it.
    glue: bool = false,
    /// It wasn't there, or read otherwise, before the story changed.
    is_new: bool = false,
};

pub const PlayRows = extern struct {
    first: [*]const PlayRow = &.{},
    len: u64 = 0,

    pub fn slice(rows: PlayRows) []const PlayRow {
        return rows.first[0..@intCast(rows.len)];
    }
};

/// An answer line of the story's (spec §8.7).
pub const Event = extern struct {
    /// What it listens for: `use(fair.fenn, .herring)`.
    text: Bytes = .empty,
    /// The areas that it reaches: `fair.quarrel, fair.fenn_stall`.
    areas: Bytes = .empty,
    /// The level that has it, or empty.
    level: Bytes = .empty,
    /// The commands that play it, for `Order.begin`: a level, and the event, which is the last.
    /// Empty for one that the story has no item for.
    opening: Bytes = .empty,
    /// Where it is written, as in `Row`.
    path: Bytes = .empty,
    line: u32 = 0,
    column: u32 = 0,
};

pub const Events = extern struct {
    first: [*]const Event = &.{},
    len: u64 = 0,

    pub fn slice(events: Events) []const Event {
        return events.first[0..@intCast(events.len)];
    }
};

/// What a fact is of.
pub const FactKind = enum(u8) {
    variable,
    /// An extern function without inputs.
    function,
    area,
    cue,
    option,

    /// Whether it has a value, or else how often it played.
    pub fn has_value(kind: FactKind) bool {
        return kind == .variable or kind == .function;
    }
};

/// How long a variable has its value.
pub const Keeping = enum(u8) {
    story,
    /// Until the story sets its level back.
    level,
    /// Until the area's next visit.
    visit,
};

/// What the story that plays holds.
pub const Fact = extern struct {
    /// As the console's `set` and `seen` have it: `fair.fenn_stall.spent`.
    path: Bytes = .empty,
    /// The level that has it, or empty.
    level: Bytes = .empty,
    /// As the console's `set` has it; empty for an area's variable before the first visit.
    value: Bytes = .empty,
    /// In words, or empty where it isn't known.
    type: Bytes = .empty,
    /// Where it is declared, as in `Row`.
    file: Bytes = .empty,
    line: u32 = 0,
    column: u32 = 0,
    /// How often it played.
    count: u32 = 0,
    kind: FactKind = .variable,
    keeping: Keeping = .story,
    /// The last turn changed it.
    is_changed: bool = false,
};

pub const Facts = extern struct {
    first: [*]const Fact = &.{},
    len: u64 = 0,

    pub fn slice(facts: Facts) []const Fact {
        return facts.first[0..@intCast(facts.len)];
    }
};

/// An expression that the writer watches.
pub const Watch = extern struct {
    text: Bytes = .empty,
    /// As the console's `print` has it, or why it has none; empty before a story plays.
    value: Bytes = .empty,
    is_failure: bool = false,
    /// The last turn changed it.
    is_changed: bool = false,
};

pub const Watches = extern struct {
    first: [*]const Watch = &.{},
    len: u64 = 0,

    pub fn slice(watches: Watches) []const Watch {
        return watches.first[0..@intCast(watches.len)];
    }
};

pub const PlayState = enum(u8) {
    /// No story plays.
    closed,
    /// A story is to play, and doesn't link yet.
    waiting,
    /// No run is going.
    idle,
    menu,
    /// The run waits until the host is done.
    use,
};

/// The player as it stands.
pub const Scene = extern struct {
    rows: PlayRows = .{},
    options: PlayRows = .{},
    events: Events = .{},
    /// In the order of the files.
    facts: Facts = .{},
    /// In the order they were given.
    watches: Watches = .{},
    /// Why the story that plays is an older one, or why none plays, and where that is.
    trouble: Row = .{},
    /// The folder or the script of the story.
    story: Bytes = .empty,
    /// The codes of the languages that the story is written in and translated to, each with a
    /// newline after it, and the one that it is played in.
    languages: Bytes = .empty,
    language: Bytes = .empty,
    /// Another one for each scene.
    number: u64 = 0,
    turns_count: u32 = 0,
    /// Commands that the changed story can't do, and waits with.
    waiting_count: u32 = 0,
    /// How often the session was played again as the story changed, which makes rows new.
    replays_count: u32 = 0,
    /// What the story's random numbers come from, if the writer chose one.
    seed: i32 = 0,
    has_seed: bool = false,
    /// The story has an area that a reader starts in.
    has_start: bool = false,
    is_right_to_left: bool = false,
    state: PlayState = .closed,
    /// The first rows went, as there were too many.
    is_cut: bool = false,
    /// The watches stand below each turn.
    has_watches_below: bool = false,

    pub const empty: Scene = .{};
};

/// The story's tests (spec §11.2) and what came of them.
pub const Tests = extern struct {
    /// Each test, by its name, with its failures below it.
    rows: Rows = .empty,
    /// What none of them reached when all had run.
    missed: Rows = .empty,
    waiting_count: u32 = 0,
    passed_count: u32 = 0,
    failed_count: u32 = 0,
    cues_count: u32 = 0,
    cues_missed: u32 = 0,
    options_count: u32 = 0,
    options_missed: u32 = 0,
    runs_always: bool = false,
    /// Whether all had run, so that the last counts say something.
    has_missed: bool = false,
    /// Something changed since then.
    is_missed_old: bool = false,

    pub const empty: Tests = .{};
};

pub const NumberKind = enum(u8) {
    /// Of what the texts are, and all of them.
    group,
    total,
    /// Of who speaks them, and of a folder: an empty name is the whole story.
    speaker,
    folder,
};

/// What some of the story's texts count (spec §11.4.7).
pub const NumberRow = extern struct {
    name: Bytes = .empty,
    texts: u32 = 0,
    words: u32 = 0,
    characters: u32 = 0,
    percent_translated: u32 = 0,
    words_translated: u32 = 0,
    characters_translated: u32 = 0,
    kind: NumberKind = .group,
};

/// The story's numbers. The folders' are always of them all; the others are the folder's.
pub const Numbers = extern struct {
    first: [*]const NumberRow = &.{},
    len: u64 = 0,
    /// How many areas and so on there are, in words.
    declared: Bytes = .empty,
    /// The language whose translation is counted too, or empty.
    language: Bytes = .empty,
    /// Empty for the whole story.
    folder: Bytes = .empty,
    /// Why there are none, or none of the language.
    message: Bytes = .empty,

    pub const empty: Numbers = .{};

    pub fn slice(numbers: Numbers) []const NumberRow {
        return numbers.first[0..@intCast(numbers.len)];
    }
};

/// The memory of the numbers, with the bytes they point to.
pub const numbers_bytes_max: u32 = 1024 * 1024;

/// What the tour knows of the lesson that it shows.
pub const LessonState = enum(u8) {
    /// No tutorial is followed.
    none,
    /// The folder has no tutorial, or one that is wrong: the report says why.
    broken,
    unsolved,
    solved,
    /// Every lesson is solved, and none was asked for: the last one is shown.
    done,
};

/// The lesson that the tour shows, as `kreate learn` checks it, with the texts that are open.
pub const Lesson = extern struct {
    /// The tutorial's folder that it is of.
    root: Bytes = .empty,
    /// Its story, a script or a folder, and its solution, as paths from where fizzy runs.
    path: Bytes = .empty,
    solution: Bytes = .empty,
    /// The script that the writer edits: the story itself, or a folder's `story.krt`.
    script: Bytes = .empty,
    title: Bytes = .empty,
    /// What it asks, from the script's comments, without their `//`.
    task: Bytes = .empty,
    hint: Bytes = .empty,
    pointer_text: Bytes = .empty,
    /// What the pointer's button opens, or empty for none (cli's `lessons.views`).
    pointer_view: Bytes = .empty,
    /// What `kreate check` and `kreate test` say of it while it isn't solved, a line each, or
    /// why there is no tutorial.
    report: Bytes = .empty,
    /// From 0.
    index: u32 = 0,
    count: u32 = 0,
    /// The first that isn't solved, or `count` once all are.
    unsolved: u32 = 0,
    state: LessonState = .none,

    pub const empty: Lesson = .{};
};

/// The memory of a lesson, with the bytes it points to.
pub const lesson_bytes_max: u32 = 256 * 1024;

/// The memory of a scene, with the bytes it points to.
pub const scene_bytes_max: u32 = 4 * 1024 * 1024;

/// Of an order.
pub const words_bytes_max: u32 = 4096;
/// The commands of a story test that begin a session, at most.
pub const opening_bytes_max: u32 = 64 * 1024;
/// The expressions of a story that are watched at once.
pub const watches_max: u32 = 64;

/// More than anyone scrolls through; what is typed next finds the others.
pub const items_max: u32 = 64;

/// The service's functions, as its root has them. What they give holds until the next call.
pub const calls = struct {
    /// Before any other. False without the memory for it.
    pub extern fn kreate_service_start(host: *const Host) callconv(.c) bool;
    /// Waits until the service's thread did what it is at.
    pub extern fn kreate_service_stop() callconv(.c) void;
    /// Says what the text of a file is that is open or was changed.
    pub extern fn kreate_service_put(path: Bytes, text: Bytes) callconv(.c) void;
    pub extern fn kreate_service_close(path: Bytes) callconv(.c) void;
    /// Says that something changed on the disk at `path`.
    pub extern fn kreate_service_news(path: Bytes) callconv(.c) void;
    /// Says that anything may have changed on the disk.
    pub extern fn kreate_service_news_everywhere() callconv(.c) void;
    /// Gives back what the open stories take, as their folder was closed.
    pub extern fn kreate_service_leave() callconv(.c) void;
    pub extern fn kreate_service_hover(place: *const Place, text: *Bytes) callconv(.c) State;
    pub extern fn kreate_service_complete(place: *const Place, items: *Items) callconv(.c) State;
    /// Waits for the answer, for a moment.
    pub extern fn kreate_service_define(
        place: *const Place,
        location: *Location,
    ) callconv(.c) State;
    /// The text of `place` laid out. Waits for it, for a moment.
    pub extern fn kreate_service_format(place: *const Place, text: *Bytes) callconv(.c) State;
    /// The problems of the open stories, once they are others than those it gave before: the
    /// errors first, then what there is to know, then the TODOs. They hold until it finds more.
    pub extern fn kreate_service_problems(found: *Found) callconv(.c) State;
    /// Sends for something at `place`, with the words of its kind. What was sent for before and
    /// didn't come yet is forgotten.
    pub extern fn kreate_service_send(
        errand: Errand,
        place: *const Place,
        words: Bytes,
    ) callconv(.c) void;
    /// What an errand found, once: `nothing` where none is out. It holds until the next one of
    /// its kind is found.
    pub extern fn kreate_service_receive(errand: Errand, found: *Found) callconv(.c) State;
    /// Tells the player to do something, after what it was told before.
    pub extern fn kreate_service_play(play: *const Play) callconv(.c) void;
    /// The player, once it isn't as it was: it holds until the next one.
    pub extern fn kreate_service_scene(scene: *Scene) callconv(.c) State;
    /// The story's tests, once they aren't as they were: they hold until the next ones.
    pub extern fn kreate_service_tests(tests: *Tests) callconv(.c) State;
    /// The story's numbers, once they are counted anew: they hold until the next ones.
    pub extern fn kreate_service_numbers(numbers: *Numbers) callconv(.c) State;
    /// The tour's lesson, once it isn't as it was: it holds until the next one.
    pub extern fn kreate_service_lesson(lesson: *Lesson) callconv(.c) State;
    /// Writes the tutorial into the folder that the writer chose, at once (cli's `init_in`):
    /// whether it could. `said` is the tutorial's folder, or why there is none. It holds until
    /// the next call.
    pub extern fn kreate_service_learn(chosen: Bytes, said: *Bytes) callconv(.c) bool;
    /// Where the writer's folder chooser for the tutorial begins, or empty. It holds until the
    /// next call.
    pub extern fn kreate_service_suggest(said: *Bytes) callconv(.c) void;
    /// Writes new files, at once, also while the service doesn't run: whether it did. `near` is
    /// the folder for a new story, or else a file or a folder of the story that gets them. `said`
    /// is the path of the new script, what came of the schemas, or why there is none. It holds
    /// until the next call.
    pub extern fn kreate_service_make(
        making: Making,
        near: Bytes,
        name: Bytes,
        said: *Bytes,
    ) callconv(.c) bool;
};

comptime {
    // Both sides have it from this file, but each with a compiler run of its own.
    assert(@sizeOf(Bytes) == 16);
    assert(@sizeOf(Place) == 40);
    assert(@sizeOf(Location) == 24);
    assert(@sizeOf(Item) == 80);
    assert(@sizeOf(Row) == 80);
    assert(@sizeOf(FileText) == 40);
    assert(@sizeOf(Snippet) == 48);
    assert(@sizeOf(Found) == 64);
    assert(@sizeOf(Span) == 24);
    assert(@sizeOf(PlayRow) == 112);
    assert(@sizeOf(Play) == 32);
    assert(@sizeOf(Event) == 88);
    assert(@sizeOf(Fact) == 96);
    assert(@sizeOf(Watch) == 40);
    assert(@sizeOf(Scene) == 240);
    assert(@sizeOf(Tests) == 64);
    assert(@sizeOf(NumberRow) == 48);
    assert(@sizeOf(Numbers) == 80);
    assert(@sizeOf(Lesson) == 176);
}
