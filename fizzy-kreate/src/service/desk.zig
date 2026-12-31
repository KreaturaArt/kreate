//! Where fizzy's thread and the service's meet. fizzy's asks each frame, and never waits but
//! for a definition or a layout: it leaves the texts that changed and the newest question of
//! each kind, and finds the answers of a frame before. The clerk (clerk.zig) takes from the desk
//! what is to do next, and lays the answers on it.
//!
//! An answer is for one text of one file, known by its hash, so that none is ever shown for a
//! text that changed since. It gets old when a story links, as what a file's names mean may be
//! written in another file: an old one is still shown while the clerk is asked again.

const std = @import("std");
const assert = std.debug.assert;
const lsp_server = @import("lsp_server");
const boundary = @import("../boundary.zig");

const State = boundary.State;
const TextStore = lsp_server.TextStore;

pub const files_max = lsp_server.limits.documents_max;
/// The longest file that kreate reads (spec §13.1).
pub const text_bytes_max: u32 = 1024 * 1024;
pub const path_bytes_max: u32 = 4096;
/// The texts that the clerk has yet to take, of which few are long.
const texts_bytes_max: u32 = 16 * text_bytes_max;
const paths_bytes_max: u32 = 1024 * 1024;
/// The names of changed files that the clerk has yet to take; of more, it looks everywhere.
pub const news_bytes_max: u32 = 64 * 1024;

pub const Kind = enum { definition, layout, completion, hover };

/// What a question is about.
pub const Key = struct {
    file: u32,
    /// Of the text that is asked about.
    hash: u64,
    offset: u32,
};

const Answer = struct {
    key: ?Key = null,
    state: State = .nothing,
    len: u32 = 0,
    epoch: u64 = 0,
    /// When it was made or found, to forget the one that is least looked at.
    used_at: u64 = 0,
};

/// How many answers of a kind are kept, and how long one may be. Two panes ask about two places,
/// each frame.
const Shelf = struct { count: u32, bytes: u32 };
const shelves = std.EnumArray(Kind, Shelf).init(.{
    .definition = .{ .count = 1, .bytes = 2 * path_bytes_max },
    .layout = .{ .count = 1, .bytes = text_bytes_max },
    .completion = .{ .count = 4, .bytes = completion_bytes_max },
    .hover = .{ .count = answers_max, .bytes = 16 * 1024 },
});
const answers_max = 8;
pub const completion_bytes_max: u32 = 512 * 1024;
pub const answer_bytes_max = text_bytes_max;

/// Where the answers of `kind` start in the desk's memory.
fn shelf_start(comptime kind: Kind) u32 {
    var start: u32 = 0;
    for (std.enums.values(Kind)) |other| {
        if (other == kind) return start;
        start += shelves.get(other).count * shelves.get(other).bytes;
    }
    unreachable;
}

const shelf_starts = starts: {
    var starts: std.EnumArray(Kind, u32) = .initUndefined();
    for (std.enums.values(Kind)) |kind| starts.set(kind, shelf_start(kind));
    break :starts starts;
};
const shelves_bytes = shelf_start(.hover) + shelves.get(.hover).count * shelves.get(.hover).bytes;

/// A file that is open in fizzy.
const File = struct {
    is_used: bool = false,
    /// Of its newest text; null for one that has to be told again.
    hash: ?u64 = null,
    /// The clerk has yet to take the text.
    has_text: bool = false,
    /// The server knows the file.
    is_sent: bool = false,
    /// It is longer than kreate reads or no UTF-8, so the server takes it from the disk.
    is_unreadable: bool = false,
    /// It was closed, and the server has yet to hear of it.
    is_closing: bool = false,

    /// Whether the server has the text of `hash`.
    fn has_sent(file: *const File, hash: u64) bool {
        return file.is_sent and !file.has_text and file.hash == hash;
    }
};

/// What the clerk is to do next.
pub const Job = union(enum) {
    nothing,
    stop,
    /// Give back what the stories take.
    leave,
    close: []const u8,
    text: Text,
    news: News,
    question: Question,

    pub const Text = struct { path: []const u8, text: []const u8, is_first: bool };
    /// The paths that changed, each with a newline after it.
    pub const News = struct { paths: []const u8, is_everywhere: bool };
    pub const Question = struct { kind: Kind, key: Key, path: []const u8 };
};

/// Where the clerk gets what it takes.
pub const Room = struct {
    path: [path_bytes_max]u8,
    text: [text_bytes_max]u8,
};

pub const Found = struct { state: State, len: u32 = 0 };

/// It must stay where it is.
pub const Desk = struct {
    io: std.Io,
    lock: std.Io.Mutex,
    /// Set when there is something to take.
    left: std.Io.Event,
    /// Set when an answer was laid down.
    answered: std.Io.Event,

    files: [files_max]File,
    paths: TextStore(files_max),
    texts: TextStore(files_max),
    /// The newest question of each kind, until the clerk takes it.
    questions: std.EnumArray(Kind, ?Key),
    /// The one the clerk is at.
    taken: ?struct { kind: Kind, key: Key },
    answers: std.EnumArray(Kind, [answers_max]Answer),
    /// Counts the links.
    epoch: u64,
    /// Counts the answers made and found.
    uses: u64,
    news_len: u32,
    is_news_everywhere: bool,
    is_leaving: bool,
    is_stopping: bool,
    /// There was no memory for the server: nothing is answered.
    is_out_of_order: bool,

    path_memory: [paths_bytes_max]u8,
    text_memory: [texts_bytes_max]u8,
    news_memory: [news_bytes_max]u8,
    shelf_memory: [shelves_bytes]u8 align(8),

    /// The memory isn't filled, so that a page of it is only used once something is there.
    pub fn init(desk: *Desk, io: std.Io) void {
        desk.io = io;
        desk.lock = .init;
        desk.left = .unset;
        desk.answered = .unset;
        desk.files = @splat(.{});
        desk.paths = .init(&desk.path_memory);
        desk.texts = .init(&desk.text_memory);
        desk.questions = .initFill(null);
        desk.taken = null;
        desk.answers = .initFill(@splat(.{}));
        desk.epoch = 0;
        desk.uses = 0;
        desk.news_len = 0;
        desk.is_news_everywhere = false;
        desk.is_leaving = false;
        desk.is_stopping = false;
        desk.is_out_of_order = false;
    }

    // What fizzy's thread does.

    pub fn put(desk: *Desk, path: []const u8, text: []const u8) void {
        desk.lock.lockUncancelable(desk.io);
        defer desk.lock.unlock(desk.io);
        // Without room for it now, a question about the file brings it again.
        _ = desk.file_of(path, text) catch return;
    }

    pub fn close(desk: *Desk, path: []const u8) void {
        desk.lock.lockUncancelable(desk.io);
        defer desk.lock.unlock(desk.io);
        const index = desk.find_file(path) orelse return;
        const file = &desk.files[index];
        desk.texts.remove(index);
        file.has_text = false;
        file.hash = null;
        if (!file.is_sent) return desk.free_file(index);
        file.is_closing = true;
        desk.left.set(desk.io);
    }

    /// Says that something changed at `path`, or anywhere for null.
    pub fn tell(desk: *Desk, path: ?[]const u8) void {
        desk.lock.lockUncancelable(desk.io);
        defer desk.lock.unlock(desk.io);
        if (path) |changed| {
            const free = desk.news_memory[desk.news_len..];
            if (changed.len + 1 > free.len) {
                desk.is_news_everywhere = true;
            } else {
                @memcpy(free[0..changed.len], changed);
                free[changed.len] = '\n';
                desk.news_len += @intCast(changed.len + 1);
            }
        } else desk.is_news_everywhere = true;
        desk.left.set(desk.io);
    }

    pub fn leave(desk: *Desk) void {
        desk.lock.lockUncancelable(desk.io);
        defer desk.lock.unlock(desk.io);
        desk.is_leaving = true;
        desk.left.set(desk.io);
    }

    pub fn stop(desk: *Desk) void {
        desk.lock.lockUncancelable(desk.io);
        defer desk.lock.unlock(desk.io);
        desk.is_stopping = true;
        desk.left.set(desk.io);
    }

    /// What is known by now, which is copied to `shown`. The clerk is asked unless that is new.
    pub fn ask(
        desk: *Desk,
        kind: Kind,
        place: *const boundary.Place,
        shown: []u8,
    ) Found {
        desk.lock.lockUncancelable(desk.io);
        defer desk.lock.unlock(desk.io);
        if (desk.is_out_of_order) return .{ .state = .nothing };
        const key = desk.key_of(place) catch |failure| return .{ .state = switch (failure) {
            error.Unreadable => .nothing,
            error.StoreFull => .pending,
        } };
        const answer = desk.find_answer(kind, key) orelse {
            desk.post(kind, key);
            return .{ .state = .pending };
        };
        if (answer.epoch != desk.epoch) desk.post(kind, key);
        return desk.show(kind, answer, shown);
    }

    /// As `ask`, but waits up to `patience` for a new answer.
    pub fn ask_and_wait(
        desk: *Desk,
        kind: Kind,
        place: *const boundary.Place,
        patience: std.Io.Duration,
        shown: []u8,
    ) Found {
        const io = desk.io;
        const start: std.Io.Clock.Timestamp = .now(io, .awake);
        const end: std.Io.Timeout = .{ .deadline = .{
            .raw = start.raw.addDuration(patience),
            .clock = .awake,
        } };
        const key = desk.post_afresh(kind, place) orelse return .{ .state = .nothing };
        // Each round needs an answer of the clerk's, who has no more than one of each kind.
        for (0..answers_max * shelves.values.len) |_| {
            desk.answered.waitTimeout(io, end) catch break;
            desk.lock.lockUncancelable(io);
            defer desk.lock.unlock(io);
            desk.answered.reset();
            const answer = desk.find_answer(kind, key) orelse continue;
            return desk.show(kind, answer, shown);
        }
        desk.lock.lockUncancelable(io);
        defer desk.lock.unlock(io);
        // No one waits for it any more.
        desk.questions.set(kind, null);
        return .{ .state = .pending };
    }

    fn post_afresh(desk: *Desk, kind: Kind, place: *const boundary.Place) ?Key {
        desk.lock.lockUncancelable(desk.io);
        defer desk.lock.unlock(desk.io);
        if (desk.is_out_of_order) return null;
        const key = desk.key_of(place) catch return null;
        desk.answers.set(kind, @splat(.{}));
        desk.answered.reset();
        desk.post(kind, key);
        return key;
    }

    fn post(desk: *Desk, kind: Kind, key: Key) void {
        if (desk.taken) |taken| {
            if (taken.kind == kind and std.meta.eql(taken.key, key)) return;
        }
        desk.questions.set(kind, key);
        desk.left.set(desk.io);
    }

    fn show(desk: *Desk, kind: Kind, answer: *Answer, shown: []u8) Found {
        assert(answer.len <= shown.len);
        desk.uses += 1;
        answer.used_at = desk.uses;
        const bytes = desk.bytes_of(kind, answer);
        @memcpy(shown[0..answer.len], bytes[0..answer.len]);
        return .{ .state = answer.state, .len = answer.len };
    }

    const FileError = error{ Unreadable, StoreFull };

    fn key_of(desk: *Desk, place: *const boundary.Place) FileError!Key {
        const text = place.text.slice();
        if (place.offset > text.len) return error.Unreadable;
        const index = try desk.file_of(place.path.slice(), text);
        const file = &desk.files[index];
        if (file.is_unreadable) return error.Unreadable;
        return .{ .file = index, .hash = file.hash.?, .offset = @intCast(place.offset) };
    }

    /// The file at `path`, whose text is `text`, which the clerk gets if it is another one.
    fn file_of(desk: *Desk, path: []const u8, text: []const u8) FileError!u32 {
        const index = desk.find_file(path) orelse try desk.new_file(path);
        const file = &desk.files[index];
        file.is_closing = false;
        const hash = std.hash.Wyhash.hash(0, text);
        if (file.hash == hash) return index;
        const is_readable = text.len <= text_bytes_max and std.unicode.utf8ValidateSlice(text);
        if (is_readable) {
            try desk.texts.put(index, text);
        } else desk.texts.remove(index);
        file.hash = hash;
        file.has_text = is_readable;
        file.is_unreadable = !is_readable;
        desk.left.set(desk.io);
        return index;
    }

    fn find_file(desk: *const Desk, path: []const u8) ?u32 {
        for (&desk.files, 0..) |*file, index| {
            if (!file.is_used) continue;
            if (std.mem.eql(u8, desk.paths.get(@intCast(index)), path)) return @intCast(index);
        }
        return null;
    }

    fn new_file(desk: *Desk, path: []const u8) FileError!u32 {
        if (path.len == 0 or path.len > path_bytes_max) return error.Unreadable;
        for (&desk.files, 0..) |*file, position| {
            if (file.is_used) continue;
            const index: u32 = @intCast(position);
            desk.paths.put(index, path) catch return error.Unreadable;
            file.* = .{ .is_used = true };
            return index;
        }
        return error.Unreadable;
    }

    fn free_file(desk: *Desk, index: u32) void {
        assert(desk.files[index].is_used and !desk.files[index].is_sent);
        desk.files[index] = .{};
        desk.paths.remove(index);
        desk.texts.remove(index);
        // Another file may have the place next.
        for (&desk.questions.values) |*question| {
            if (question.*) |key| {
                if (key.file == index) question.* = null;
            }
        }
        for (&desk.answers.values) |*answers| {
            for (answers) |*answer| {
                if (answer.key) |key| {
                    if (key.file == index) answer.* = .{};
                }
            }
        }
    }

    fn find_answer(desk: *Desk, kind: Kind, key: Key) ?*Answer {
        for (desk.answers.getPtr(kind)) |*answer| {
            if (answer.key) |other| {
                if (std.meta.eql(other, key)) return answer;
            }
        }
        return null;
    }

    fn bytes_of(desk: *Desk, kind: Kind, answer: *const Answer) []u8 {
        const first: [*]const Answer = desk.answers.getPtr(kind);
        const position: u32 = @intCast(answer - first);
        const shelf = shelves.get(kind);
        assert(position < shelf.count);
        const start = shelf_starts.get(kind) + position * shelf.bytes;
        return desk.shelf_memory[start..][0..shelf.bytes];
    }

    // What the clerk does.

    /// What is to do next, copied to `room`. A question comes before the texts of other files,
    /// and after that of its own.
    pub fn take(desk: *Desk, room: *Room) Job {
        desk.lock.lockUncancelable(desk.io);
        defer desk.lock.unlock(desk.io);
        assert(desk.taken == null);
        if (desk.is_stopping) return .stop;
        if (desk.is_leaving) {
            desk.is_leaving = false;
            desk.forget_all();
            return .leave;
        }
        for (std.enums.values(Kind)) |kind| {
            const key = desk.questions.get(kind) orelse continue;
            const file = &desk.files[key.file];
            if (file.has_text) continue;
            desk.questions.set(kind, null);
            // There is a newer text, or none.
            if (!file.has_sent(key.hash)) continue;
            desk.taken = .{ .kind = kind, .key = key };
            const path = desk.copy_path(key.file, room);
            return .{ .question = .{ .kind = kind, .key = key, .path = path } };
        }
        for (desk.questions.values) |question| {
            const key = question orelse continue;
            if (desk.files[key.file].has_text) return desk.take_text(key.file, room);
        }
        for (&desk.files, 0..) |*file, index| {
            if (file.has_text) return desk.take_text(@intCast(index), room);
            const is_gone = file.is_closing or file.is_unreadable;
            if (file.is_sent and is_gone) return desk.take_closed(@intCast(index), room);
        }
        return desk.take_news(room);
    }

    /// The server has no files from now on: those still open are to come again.
    fn forget_all(desk: *Desk) void {
        for (&desk.files, 0..) |*file, index| {
            if (!file.is_used) continue;
            file.is_sent = false;
            if (!file.has_text and !file.is_unreadable) file.hash = null;
            if (file.is_closing) desk.free_file(@intCast(index));
        }
        desk.questions = .initFill(null);
        desk.answers = .initFill(@splat(.{}));
        desk.news_len = 0;
        desk.is_news_everywhere = false;
        desk.is_out_of_order = false;
        desk.epoch += 1;
    }

    fn copy_path(desk: *const Desk, index: u32, room: *Room) []const u8 {
        const path = desk.paths.get(index);
        assert(path.len > 0 and path.len <= room.path.len);
        @memcpy(room.path[0..path.len], path);
        return room.path[0..path.len];
    }

    fn take_text(desk: *Desk, index: u32, room: *Room) Job {
        const file = &desk.files[index];
        assert(file.has_text and !file.is_closing);
        const text = desk.texts.get(index);
        @memcpy(room.text[0..text.len], text);
        const is_first = !file.is_sent;
        const taken = room.text[0..text.len];
        desk.texts.remove(index);
        file.has_text = false;
        file.is_sent = true;
        const path = desk.copy_path(index, room);
        return .{ .text = .{ .path = path, .text = taken, .is_first = is_first } };
    }

    fn take_closed(desk: *Desk, index: u32, room: *Room) Job {
        const file = &desk.files[index];
        const path = desk.copy_path(index, room);
        file.is_sent = false;
        if (file.is_closing) desk.free_file(index);
        return .{ .close = path };
    }

    fn take_news(desk: *Desk, room: *Room) Job {
        const is_everywhere = desk.is_news_everywhere;
        const paths = desk.news_memory[0..desk.news_len];
        desk.news_len = 0;
        desk.is_news_everywhere = false;
        if (paths.len == 0 and !is_everywhere) return .nothing;
        @memcpy(room.text[0..paths.len], paths);
        return .{ .news = .{ .paths = room.text[0..paths.len], .is_everywhere = is_everywhere } };
    }

    /// Lays down the answer to the question that was taken.
    pub fn answer_taken(desk: *Desk, state: State, bytes: []const u8) void {
        desk.lock.lockUncancelable(desk.io);
        defer desk.lock.unlock(desk.io);
        const kind = desk.taken.?.kind;
        const key = desk.taken.?.key;
        desk.taken = null;
        const answer = desk.find_answer(kind, key) orelse desk.oldest_answer(kind);
        const place = desk.bytes_of(kind, answer);
        const fits = bytes.len <= place.len;
        desk.uses += 1;
        answer.* = .{
            .key = key,
            .state = if (fits) state else .nothing,
            .len = if (fits) @intCast(bytes.len) else 0,
            .epoch = desk.epoch,
            .used_at = desk.uses,
        };
        if (fits) @memcpy(place[0..bytes.len], bytes);
        desk.answered.set(desk.io);
    }

    fn oldest_answer(desk: *Desk, kind: Kind) *Answer {
        const answers = desk.answers.getPtr(kind)[0..shelves.get(kind).count];
        var oldest = &answers[0];
        for (answers[1..]) |*answer| {
            if (answer.used_at < oldest.used_at) oldest = answer;
        }
        return oldest;
    }

    /// Says that a story linked, which may change what there is to say of any place.
    pub fn count_link(desk: *Desk) void {
        desk.lock.lockUncancelable(desk.io);
        defer desk.lock.unlock(desk.io);
        desk.epoch += 1;
    }

    pub fn give_up(desk: *Desk) void {
        desk.lock.lockUncancelable(desk.io);
        defer desk.lock.unlock(desk.io);
        desk.is_out_of_order = true;
    }
};
