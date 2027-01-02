//! The service behind the plugin: kreate itself, in fizzy's process but on a thread of its own.
//! It is the root of an object that is compiled with every safety check, whatever fizzy and the
//! plugin are compiled as (build.zig): a wrong turn then ends fizzy with a message, and never
//! goes on with wrong data. What it hands the plugin is in boundary.zig.
//!
//! All its memory is one block, asked for at the start, of which the system gives a page once it
//! is used; the language server's is asked for when a file is open that it serves.

const std = @import("std");
const builtin = @import("builtin");
const assert = std.debug.assert;
const lsp_server = @import("lsp_server");
const boundary = @import("boundary.zig");
const Clerk = @import("service/clerk.zig").Clerk;
const counter_module = @import("service/counter.zig");
const Counter = counter_module.Counter;
const desk_module = @import("service/desk.zig");
const Stand = @import("service/stand.zig").Stand;
const Maker = @import("service/maker.zig").Maker;
const wire = @import("service/wire.zig");

const Bytes = boundary.Bytes;
const Desk = desk_module.Desk;
const State = boundary.State;

/// How long fizzy may stand still for an answer, while a story links.
const patience: std.Io.Duration = .fromMilliseconds(1000);

pub const Service = struct {
    /// It has no threads to give, and takes none of the process's signals.
    threaded: std.Io.Threaded,
    host: boundary.Host,
    desk: Desk,
    counter: Counter,
    stand: Stand,
    clerk: Clerk,
    thread: ?std.Thread,
    /// What fizzy's thread was last given.
    shown: std.EnumArray(desk_module.Kind, Shown),
    items: [boundary.items_max]boundary.Item,

    const Shown = struct { bytes: [desk_module.answer_bytes_max]u8 align(8) };

    /// The memory isn't filled. No thread works at the desk yet.
    pub fn init(service: *Service, host: *const boundary.Host) void {
        service.threaded = .init_single_threaded;
        service.host = host.*;
        service.desk.init(service.threaded.io());
        service.counter.init(service.threaded.io(), &service.desk.left);
        service.stand.init(service.threaded.io(), &service.desk.left);
        service.clerk.init(&service.desk, &service.counter, &service.stand, &service.host);
        service.thread = null;
    }

    pub fn start(service: *Service) std.Thread.SpawnError!void {
        assert(service.thread == null);
        service.thread = try .spawn(.{}, Clerk.work, .{&service.clerk});
    }

    pub fn deinit(service: *Service) void {
        service.desk.stop();
        if (service.thread) |thread| thread.join();
        service.thread = null;
        service.clerk.deinit();
    }

    pub fn hover(service: *Service, place: *const boundary.Place, text: *Bytes) State {
        const shown = &service.shown.getPtr(.hover).bytes;
        const found = service.desk.ask(.hover, place, shown);
        text.* = .of(shown[0..found.len]);
        return found.state;
    }

    pub fn complete(
        service: *Service,
        place: *const boundary.Place,
        items: *boundary.Items,
    ) State {
        const shown = &service.shown.getPtr(.completion).bytes;
        items.* = .empty;
        const found = service.desk.ask(.completion, place, shown);
        if (found.state != .found) return found.state;
        const unpacked = wire.unpack_items(shown[0..found.len], &service.items);
        items.* = .{ .first = unpacked.ptr, .len = unpacked.len };
        return .found;
    }

    pub fn define(
        service: *Service,
        place: *const boundary.Place,
        location: *boundary.Location,
    ) State {
        const shown = &service.shown.getPtr(.definition).bytes;
        location.* = .{};
        const found = service.desk.ask_and_wait(.definition, place, patience, shown);
        if (found.state == .found) location.* = wire.unpack_location(shown[0..found.len]);
        return found.state;
    }

    pub fn format(service: *Service, place: *const boundary.Place, text: *Bytes) State {
        const shown = &service.shown.getPtr(.layout).bytes;
        const found = service.desk.ask_and_wait(.layout, place, patience, shown);
        text.* = .of(shown[0..found.len]);
        return found.state;
    }

    pub fn send(
        service: *Service,
        errand: boundary.Errand,
        place: *const boundary.Place,
        words: []const u8,
    ) void {
        // A search is about no file.
        if (place.path.len > 0) service.desk.put(place.path.slice(), place.text.slice());
        service.counter.send(errand, place, words);
    }
};

/// The one there is, which only fizzy's thread changes.
var the_service: ?*Service = null;

/// Only fizzy's thread has it make something.
var maker: Maker = undefined;

/// An object's own stack traces don't compile with Zig 0.17.1 for Windows on ARM and Microsoft's
/// libraries. Little is lost: a failed check is fizzy's to report, with a trace by fizzy.
const has_traces = builtin.cpu.arch != .aarch64 or builtin.abi != .msvc;

pub const std_options: std.Options = .{
    .allow_stack_tracing = has_traces and !builtin.strip_debug_info,
};

/// A failed check of the service's ends fizzy as one of the plugin's does.
pub const panic = std.debug.FullPanic(end_fizzy);

fn end_fizzy(message: []const u8, address: ?usize) noreturn {
    @branchHint(.cold);
    if (the_service) |running| running.host.panic(.of(message), address orelse @returnAddress());
    std.debug.defaultPanic(message, address);
}

/// The calls that boundary.zig declares.
const exports = struct {
    fn kreate_service_start(host: *const boundary.Host) callconv(.c) bool {
        assert(the_service == null);
        const pages = std.heap.page_allocator;
        const alignment: std.mem.Alignment = .of(Service);
        // `create` would fill it.
        const memory = pages.rawAlloc(@sizeOf(Service), alignment, @returnAddress()) orelse
            return false;
        const started: *Service = @ptrCast(@alignCast(memory));
        started.init(host);
        started.start() catch {
            pages.rawFree(memory[0..@sizeOf(Service)], alignment, @returnAddress());
            return false;
        };
        the_service = started;
        return true;
    }

    fn kreate_service_stop() callconv(.c) void {
        const running = the_service orelse return;
        running.deinit();
        the_service = null;
        const memory: [*]u8 = @ptrCast(running);
        const alignment: std.mem.Alignment = .of(Service);
        const pages = std.heap.page_allocator;
        pages.rawFree(memory[0..@sizeOf(Service)], alignment, @returnAddress());
    }

    fn kreate_service_put(path: Bytes, text: Bytes) callconv(.c) void {
        if (the_service) |running| running.desk.put(path.slice(), text.slice());
    }

    fn kreate_service_close(path: Bytes) callconv(.c) void {
        if (the_service) |running| running.desk.close(path.slice());
    }

    fn kreate_service_news(path: Bytes) callconv(.c) void {
        if (the_service) |running| running.desk.tell(path.slice());
    }

    fn kreate_service_news_everywhere() callconv(.c) void {
        if (the_service) |running| running.desk.tell(null);
    }

    fn kreate_service_leave() callconv(.c) void {
        if (the_service) |running| running.desk.leave();
    }

    fn kreate_service_hover(place: *const boundary.Place, text: *Bytes) callconv(.c) State {
        text.* = .empty;
        const running = the_service orelse return .nothing;
        return running.hover(place, text);
    }

    fn kreate_service_complete(
        place: *const boundary.Place,
        items: *boundary.Items,
    ) callconv(.c) State {
        items.* = .empty;
        const running = the_service orelse return .nothing;
        return running.complete(place, items);
    }

    fn kreate_service_define(
        place: *const boundary.Place,
        location: *boundary.Location,
    ) callconv(.c) State {
        location.* = .{};
        const running = the_service orelse return .nothing;
        return running.define(place, location);
    }

    fn kreate_service_format(place: *const boundary.Place, text: *Bytes) callconv(.c) State {
        text.* = .empty;
        const running = the_service orelse return .nothing;
        return running.format(place, text);
    }

    fn kreate_service_problems(found: *boundary.Found) callconv(.c) State {
        const running = the_service orelse return .nothing;
        found.* = running.counter.receive_problems() orelse return .nothing;
        return .found;
    }

    fn kreate_service_send(
        errand: boundary.Errand,
        place: *const boundary.Place,
        words: Bytes,
    ) callconv(.c) void {
        if (the_service) |running| running.send(errand, place, words.slice());
    }

    fn kreate_service_receive(
        errand: boundary.Errand,
        found: *boundary.Found,
    ) callconv(.c) State {
        const running = the_service orelse return .nothing;
        return running.counter.receive(errand, found);
    }

    fn kreate_service_play(play: *const boundary.Play) callconv(.c) void {
        if (the_service) |running| running.stand.send(play);
    }

    fn kreate_service_scene(scene: *boundary.Scene) callconv(.c) State {
        const running = the_service orelse return .nothing;
        scene.* = running.stand.receive() orelse return .nothing;
        return .found;
    }

    fn kreate_service_tests(tests: *boundary.Tests) callconv(.c) State {
        const running = the_service orelse return .nothing;
        tests.* = running.stand.receive_tests() orelse return .nothing;
        return .found;
    }

    fn kreate_service_numbers(numbers: *boundary.Numbers) callconv(.c) State {
        const running = the_service orelse return .nothing;
        numbers.* = running.stand.receive_numbers() orelse return .nothing;
        return .found;
    }

    fn kreate_service_lesson(lesson: *boundary.Lesson) callconv(.c) State {
        const running = the_service orelse return .nothing;
        lesson.* = running.stand.receive_lesson() orelse return .nothing;
        return .found;
    }

    fn kreate_service_learn(chosen: Bytes, said: *Bytes) callconv(.c) bool {
        var threaded: std.Io.Threaded = .init_single_threaded;
        const written = maker.learn(threaded.io(), chosen.slice());
        said.* = .of(maker.said());
        return written;
    }

    fn kreate_service_suggest(said: *Bytes) callconv(.c) void {
        var threaded: std.Io.Threaded = .init_single_threaded;
        maker.suggest(threaded.io());
        said.* = .of(maker.said());
    }

    fn kreate_service_make(
        making: boundary.Making,
        near: Bytes,
        name: Bytes,
        said: *Bytes,
    ) callconv(.c) bool {
        var threaded: std.Io.Threaded = .init_single_threaded;
        const has_made = maker.make(threaded.io(), making, near.slice(), name.slice());
        said.* = .of(maker.said());
        return has_made;
    }
};

comptime {
    // By their names, so that one that is missing here or there is found.
    for (@typeInfo(boundary.calls).@"struct".decl_names) |name| {
        const own = @field(exports, name);
        assert(@TypeOf(own) == @TypeOf(@field(boundary.calls, name)));
        @export(&own, .{ .name = name });
    }
}

test {
    _ = @import("service/tray.zig");
    _ = @import("service/errands_test.zig");
    _ = @import("service/desk.zig");
    _ = @import("service/outbox.zig");
    _ = @import("service/player_test.zig");
    _ = @import("service/beginnings_test.zig");
    _ = @import("service/facts_test.zig");
    _ = @import("service/watches_test.zig");
    _ = @import("service/story_tests_test.zig");
    _ = @import("service/test_script.zig");
    _ = @import("service/census_test.zig");
    _ = @import("service/guide.zig");
    _ = @import("service/guide_test.zig");
    _ = @import("service/snippets_test.zig");
    _ = @import("service/maker_test.zig");
    _ = @import("service/help_topics_test.zig");
    _ = @import("snippets.zig");
    _ = @import("service/stage.zig");
    _ = @import("service/stand.zig");
    _ = @import("service/service_test.zig");
    _ = wire;
    _ = lsp_server;
}
