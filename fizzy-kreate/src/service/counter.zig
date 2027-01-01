//! Where fizzy's thread sends the clerk for something that takes its time, beside the desk
//! (desk.zig), where it asks in every frame: a list of places, a search, a change of files. It
//! goes on, and finds what came of it at the counter some frames later. Of each kind there is
//! one errand at most, the last one that was sent. The story's problems are here too, which the
//! clerk brings of itself.

const std = @import("std");
const assert = std.debug.assert;
const boundary = @import("../boundary.zig");
const path_bytes_max = @import("desk.zig").path_bytes_max;
const Tray = @import("tray.zig").Tray;

const Errand = boundary.Errand;
const Found = boundary.Found;
const State = boundary.State;

/// All of a story's script (spec §11.5.9), twice.
const files_bytes_max: u32 = 8 * 1024 * 1024;

const RowsTray = Tray(Found, boundary.rows_bytes_max);
const FilesTray = Tray(Found, files_bytes_max);

/// What an errand is about.
pub const Job = struct {
    /// Empty for a search, which is about no file.
    path: []const u8,
    /// Of the text whose `offset` is meant.
    hash: u64,
    offset: u32,
    words: []const u8,
    path_memory: [path_bytes_max]u8,
    words_memory: [boundary.words_bytes_max]u8,

    fn set(job: *Job, path: []const u8, hash: u64, offset: u32, words: []const u8) void {
        assert(path.len <= job.path_memory.len and words.len <= job.words_memory.len);
        @memcpy(job.path_memory[0..path.len], path);
        @memcpy(job.words_memory[0..words.len], words);
        job.path = job.path_memory[0..path.len];
        job.words = job.words_memory[0..words.len];
        job.hash = hash;
        job.offset = offset;
    }
};

const Stage = enum { idle, sent, taken };

/// It must stay where it is.
pub const Counter = struct {
    io: std.Io,
    lock: std.Io.Mutex,
    /// The clerk's bell, which is the desk's.
    left: *std.Io.Event,
    stages: std.EnumArray(Errand, Stage),
    jobs: std.EnumArray(Errand, Job),
    problems: RowsTray,
    outline: RowsTray,
    references: RowsTray,
    search: RowsTray,
    rename: FilesTray,
    fix: FilesTray,
    snippets: RowsTray,
    build: RowsTray,

    /// The memory isn't filled.
    pub fn init(counter: *Counter, io: std.Io, left: *std.Io.Event) void {
        counter.io = io;
        counter.lock = .init;
        counter.left = left;
        counter.stages = .initFill(.idle);
        counter.problems.init();
        counter.outline.init();
        counter.references.init();
        counter.search.init();
        counter.rename.init();
        counter.fix.init();
        counter.snippets.init();
        counter.build.init();
    }

    // What fizzy's thread does.

    /// Words that are too long are cut, and find nothing.
    pub fn send(
        counter: *Counter,
        errand: Errand,
        place: *const boundary.Place,
        words: []const u8,
    ) void {
        const path = place.path.slice();
        const text = place.text.slice();
        if (path.len > path_bytes_max or place.offset > text.len) return;
        const kept = words[0..@min(words.len, boundary.words_bytes_max)];
        const hash = boundary.hash_of(text);
        counter.lock.lockUncancelable(counter.io);
        defer counter.lock.unlock(counter.io);
        // What came of the one before isn't wanted any more, but fizzy may still show an older one.
        counter.forget_found(errand);
        counter.jobs.getPtr(errand).set(path, hash, @intCast(place.offset), kept);
        counter.stages.set(errand, .sent);
        counter.left.set(counter.io);
    }

    pub fn receive(counter: *Counter, errand: Errand, found: *Found) State {
        counter.lock.lockUncancelable(counter.io);
        defer counter.lock.unlock(counter.io);
        if (counter.take_found(errand)) |taken| {
            found.* = taken;
            return .found;
        }
        return if (counter.stages.get(errand) == .idle) .nothing else .pending;
    }

    pub fn receive_problems(counter: *Counter) ?Found {
        counter.lock.lockUncancelable(counter.io);
        defer counter.lock.unlock(counter.io);
        return counter.problems.take();
    }

    fn take_found(counter: *Counter, errand: Errand) ?Found {
        return switch (errand) {
            .outline => counter.outline.take(),
            .references => counter.references.take(),
            .search => counter.search.take(),
            .rename => counter.rename.take(),
            .fix => counter.fix.take(),
            .snippets => counter.snippets.take(),
            .build => counter.build.take(),
        };
    }

    fn forget_found(counter: *Counter, errand: Errand) void {
        switch (errand) {
            .outline => counter.outline.forget(),
            .references => counter.references.forget(),
            .search => counter.search.forget(),
            .rename => counter.rename.forget(),
            .fix => counter.fix.forget(),
            .snippets => counter.snippets.forget(),
            .build => counter.build.forget(),
        }
    }

    // What the clerk does.

    pub fn take(counter: *Counter, job: *Job) ?Errand {
        counter.lock.lockUncancelable(counter.io);
        defer counter.lock.unlock(counter.io);
        for (std.enums.values(Errand)) |errand| {
            if (counter.stages.get(errand) != .sent) continue;
            counter.stages.set(errand, .taken);
            const sent = counter.jobs.getPtr(errand);
            job.set(sent.path, sent.hash, sent.offset, sent.words);
            return errand;
        }
        return null;
    }

    /// The memory for what comes of `errand`, which was taken.
    pub fn start(counter: *Counter, errand: Errand) []align(8) u8 {
        counter.lock.lockUncancelable(counter.io);
        defer counter.lock.unlock(counter.io);
        return switch (errand) {
            .outline => counter.outline.start(),
            .references => counter.references.start(),
            .search => counter.search.start(),
            .rename => counter.rename.start(),
            .fix => counter.fix.start(),
            .snippets => counter.snippets.start(),
            .build => counter.build.start(),
        };
    }

    /// Lays down what was made in the memory of `start`, unless it was sent for again.
    pub fn finish(counter: *Counter, errand: Errand, found: Found) void {
        counter.lock.lockUncancelable(counter.io);
        defer counter.lock.unlock(counter.io);
        if (counter.stages.get(errand) != .taken) return;
        counter.stages.set(errand, .idle);
        switch (errand) {
            .outline => counter.outline.finish(found),
            .references => counter.references.finish(found),
            .search => counter.search.finish(found),
            .rename => counter.rename.finish(found),
            .fix => counter.fix.finish(found),
            .snippets => counter.snippets.finish(found),
            .build => counter.build.finish(found),
        }
    }

    pub fn start_problems(counter: *Counter) []align(8) u8 {
        counter.lock.lockUncancelable(counter.io);
        defer counter.lock.unlock(counter.io);
        return counter.problems.start();
    }

    pub fn finish_problems(counter: *Counter, found: Found) void {
        counter.lock.lockUncancelable(counter.io);
        defer counter.lock.unlock(counter.io);
        counter.problems.finish(found);
    }
};
