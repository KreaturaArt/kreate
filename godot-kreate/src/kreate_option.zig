//! An option of the menu that waits, as a game gets it with the signal `options` (spec §12.4).

const std = @import("std");
const Allocator = std.mem.Allocator;
const godot = @import("godot");
const kreate = @import("kreate");
const members = @import("members.zig");
const objects = @import("objects.zig");
const KreateLine = @import("kreate_line.zig").KreateLine;

const Object = godot.class.Object;
const RefCounted = godot.class.RefCounted;
const Registry = godot.extension.Registry;
const String = godot.builtin.String;

pub const KreateOption = struct {
    base: *RefCounted,
    allocator: Allocator,
    /// Its place in the menu, for `Kreate.pick`.
    index: i64 = 0,
    /// Its title, with the title's tags, spans and speaker. Null only for one that a script made.
    line: ?*KreateLine = null,
    /// Whether it can be picked, or is greyed: picking a greyed one plays its refusal.
    available: bool = false,
    /// Whether picking it does something: it is available, or it has a refusal.
    answers: bool = false,
    /// Names it in replays, whatever else of the story is edited (spec §11.1.1).
    key: i64 = 0,

    pub fn register(registry: *Registry) void {
        const class = registry.createClass(KreateOption, registry.allocator, .{
            .name = "KreateOption",
        });
        inline for (.{ "index", "title", "line", "available", "answers", "key" }) |name| {
            members.add_property(class, KreateOption, name, "");
        }
    }

    pub fn unregister(registry: *Registry) void {
        registry.removeClass(KreateOption);
    }

    // lint: allow recursion: it calls the allocator's.
    pub fn create(allocator: *Allocator) !*KreateOption {
        const option = try allocator.create(KreateOption);
        option.* = .{ .base = .init(), .allocator = allocator.* };
        option.base.setInstance(KreateOption, option);
        return option;
    }

    pub fn recreate(allocator: *Allocator, object: *Object) *KreateOption {
        const option = allocator.create(KreateOption) catch @panic("out of memory");
        option.* = .{ .base = @ptrCast(object), .allocator = allocator.* };
        option.base.setInstance(KreateOption, option);
        return option;
    }

    // lint: allow recursion: it calls the base's and the allocator's.
    pub fn destroy(option: *KreateOption, allocator: *Allocator) void {
        if (option.line) |line| line.release();
        option.base.destroy();
        allocator.destroy(option);
    }

    pub fn release(option: *KreateOption) void {
        objects.release(option);
    }

    /// The option at `index` of the menu that waits. The caller holds it.
    pub fn of(
        allocator: *Allocator,
        story: *const kreate.Story,
        index: u32,
        speaker_id: ?u64,
    ) *KreateOption {
        const offered = story.offered()[index];
        const option = objects.make(KreateOption, allocator);
        option.index = index;
        option.line = .of(allocator, story, &story.run.menu, offered.title, speaker_id);
        option.available = offered.available;
        const record = &story.linked.tables.options[offered.option];
        option.answers = offered.available or record.flags.refusal;
        option.key = @bitCast(offered.key);
        return option;
    }

    // What a game reads.

    pub fn get_index(option: *KreateOption) i64 {
        return option.index;
    }

    pub fn get_title(option: *KreateOption) String {
        const line = option.line orelse return .init();
        return line.get_text();
    }

    pub fn get_line(option: *KreateOption) ?*KreateLine {
        const line = option.line orelse return null;
        _ = line.base.reference();
        return line;
    }

    pub fn get_available(option: *KreateOption) bool {
        return option.available;
    }

    pub fn get_answers(option: *KreateOption) bool {
        return option.answers;
    }

    pub fn get_key(option: *KreateOption) i64 {
        return option.key;
    }
};
