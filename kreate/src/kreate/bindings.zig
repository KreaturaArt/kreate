//! A Zig core's side of a story (spec §11.3.3, M5.1.6). `kreate bind --zig` writes a file of
//! declarations from the linked story: its enums, levels, actors, areas, events and
//! externs (`Names`).
//! `Bound` makes a story of them that a core plays by those names: it sends typed events,
//! and its `Host` declares a function per extern it implements, checked when it compiles.
//!
//! The enums stand in the story's order, their items too, so an item's place in its Zig
//! `enum` is its place in the story's. `memory_bytes` and `init` check that against the
//! linked story they are given, and refuse one the bindings weren't written from.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = core.limits;
const runtime = @import("runtime");
const compiler = @import("compiler");
const kreate_data = @import("kreate_data");
const story_module = @import("story.zig");
const bindings_data = @import("bindings_data.zig");
const bindings_languages = @import("bindings_languages.zig");
const bindings_texts = @import("bindings_texts.zig");
const languages = @import("languages.zig");
const reloads = @import("reloads.zig");
const state_module = @import("state.zig");
const replacements = @import("replacements.zig");

const values = runtime.values;
const Value = values.Value;
const Heap = values.Heap;
const Carver = compiler.memory_carver.Carver;
const Linked = compiler.story_linked.Linked;
const VariableKind = compiler.story_linked.VariableKind;
const Pack = compiler.pack_image.Pack;
const Path = compiler.story_state_keys.Path;
const Story = story_module.Story;
const EventSetting = story_module.EventSetting;
const Setting = story_module.Setting;
const WholeRange = core.WholeRange;
const none = std.math.maxInt(u32);

pub const DataFile = bindings_data.File;
pub const Text = bindings_data.Text;
pub const Template = bindings_data.Template;
pub const Texts = bindings_texts.Texts;
/// An entry of a data map that no enum keys: its key and its value, in written order.
pub const Entry = kreate_data.Entry;
/// An entry of a data map marked `kreate: area`: its key is the bindings' `Area`.
pub const KeyedEntry = kreate_data.KeyedEntry;

/// A story enum, `type` its Zig `enum`.
pub const Enum = struct { name: []const u8, type: type };

/// An extern function: the types it takes, and its fallback's, which it returns.
pub const Function = struct { path: []const u8, parameters: []const type, result: type };

/// An extern routine: the types it takes.
pub const Routine = struct { path: []const u8, parameters: []const type };

/// What the generated file declares: every list in the linked story's order.
pub const Names = struct {
    enums: []const Enum,
    /// An `enum` of the level folders' names.
    level: type,
    /// A `union(enum)` of `character` and `prop`, each an `enum` of their paths.
    actor: type,
    /// An `enum` of the areas' paths.
    area: type,
    /// A `union(area)`, each payload the area's variables as optional settings.
    area_settings: type,
    /// A `union(enum)` with a field per item, its payload the settings its event carries.
    event: type,
    functions: []const Function,
    routines: []const Routine,
    /// An `enum` of the data files' paths, in `data`'s order.
    data_file: type,
    data: []const DataFile,
    /// An `enum` of the languages' codes, the source language first.
    language: type = enum { en },
    /// The bytes of each other language's pack, a declaration by its code. One that has none
    /// is only there if a dev build gives its pack.
    packs: type = struct {},
    /// A `Host` declares every extern: for a release build (§11.3.3).
    strict: bool = false,
};

pub const Error = story_module.Error || error{
    /// The linked story isn't the one the bindings were written from: its enums, levels,
    /// actors, externs or languages differ, or the types of its data, or an area they name is gone.
    /// Write the bindings again and rebuild.
    BindingsDiffer,
};

/// A parameter's or a value's type at run time: its kind, a set's enum by its place, and which
/// integer a whole number is.
const Shape = struct {
    kind: VariableKind,
    enum_place: u32 = none,
    word: WholeRange.Word = .i32,
};

const ExternShape = struct {
    path: []const u8,
    parameters: []const Shape,
    /// A function's result, `unknown` for a routine.
    result: VariableKind,
};

/// `Names` without its types, for the check against a linked story.
const Shapes = struct {
    enum_names: []const []const u8,
    enum_items: []const []const [:0]const u8,
    levels: []const [:0]const u8,
    characters: []const [:0]const u8,
    props: []const [:0]const u8,
    areas: []const [:0]const u8,
    functions: []const ExternShape,
    routines: []const ExternShape,
    languages: []const [:0]const u8,

    fn of(comptime names: Names) Shapes {
        comptime {
            var enum_names: [names.enums.len][]const u8 = undefined;
            var enum_items: [names.enums.len][]const [:0]const u8 = undefined;
            for (names.enums, 0..) |declared, place| {
                enum_names[place] = declared.name;
                enum_items[place] = std.meta.fieldNames(declared.type);
            }
            var functions: [names.functions.len]ExternShape = undefined;
            for (names.functions, 0..) |function, place| functions[place] = .{
                .path = function.path,
                .parameters = shapes_of(names, function.parameters),
                .result = shape_of(names, function.result).kind,
            };
            var routines: [names.routines.len]ExternShape = undefined;
            for (names.routines, 0..) |routine, place| routines[place] = .{
                .path = routine.path,
                .parameters = shapes_of(names, routine.parameters),
                .result = .unknown,
            };
            const enum_names_kept = enum_names;
            const enum_items_kept = enum_items;
            const functions_kept = functions;
            const routines_kept = routines;
            return .{
                .enum_names = &enum_names_kept,
                .enum_items = &enum_items_kept,
                .levels = std.meta.fieldNames(names.level),
                .characters = std.meta.fieldNames(@FieldType(names.actor, "character")),
                .props = std.meta.fieldNames(@FieldType(names.actor, "prop")),
                .areas = std.meta.fieldNames(names.area),
                .functions = &functions_kept,
                .routines = &routines_kept,
                .languages = std.meta.fieldNames(names.language),
            };
        }
    }
};

fn shapes_of(comptime names: Names, comptime types: []const type) []const Shape {
    comptime {
        var shapes: [types.len]Shape = undefined;
        for (types, 0..) |the_type, place| shapes[place] = shape_of(names, the_type);
        const kept = shapes;
        return &kept;
    }
}

fn shape_of(comptime names: Names, comptime T: type) Shape {
    return switch (T) {
        // What an `int` parameter with a range is (`WholeRange.word`), or one without.
        u8, i8, u16, i16, i32 => .{ .kind = .whole, .word = word_of(T) },
        f32 => .{ .kind = .decimal },
        bool => .{ .kind = .truth },
        []const u8 => .{ .kind = .text },
        else => .{ .kind = .set, .enum_place = enum_place(names, ItemOf(T)) },
    };
}

fn word_of(comptime T: type) WholeRange.Word {
    for (std.enums.values(WholeRange.Word)) |word| {
        if (word.Type() == T) return word;
    } else unreachable;
}

/// The enum of an item, or of the items an `EnumSet` holds.
fn ItemOf(comptime T: type) type {
    return if (@typeInfo(T) == .@"enum") T else T.Key;
}

fn enum_place(comptime names: Names, comptime E: type) u32 {
    comptime {
        for (names.enums, 0..) |declared, place| {
            if (declared.type == E) return place;
        }
        @compileError(@typeName(E) ++ " is no enum of the story");
    }
}

/// The place of the extern routine `path` in `names.routines`.
fn routine_place(comptime names: Names, comptime path: []const u8) u32 {
    comptime {
        @setEvalBranchQuota(evaluation_quota);
        for (names.routines, 0..) |routine, place| {
            if (std.mem.eql(u8, routine.path, path)) return place;
        }
        @compileError("the story has no extern routine '" ++ path ++ "'");
    }
}

/// The story the bindings `names` name, played by a core whose functions `Host` declares
/// and whose state `Context` points at: each takes it first. Made in place with `init`, it
/// mustn't move after, as the story calls the host through its address.
pub fn Bound(comptime names: Names, comptime Context: type, comptime Host: type) type {
    @setEvalBranchQuota(evaluation_quota);
    if (mistake(names, Context, Host)) |message| @compileError(message);
    return struct {
        const Self = @This();
        const shapes: Shapes = .of(names);
        const Item = std.meta.Tag(names.event);
        const Actor = names.actor;
        const Character = @FieldType(Actor, "character");
        const Prop = @FieldType(Actor, "prop");
        const Area = names.area;
        pub const Language = names.language;
        /// The bytes of each language's pack, or null for one that isn't there.
        pub const Packs = bindings_languages.Packs(Language);

        /// Every call the bindings don't type: `step`, `pick`, `resume`, saves and loads. A
        /// data file is replaced with `set_data` below, never the story's own: that one
        /// leaves the decoded values as they were.
        story: Story,
        context: Context,
        /// The shipped data, decoded in the story's memory.
        data_shipped: *const bindings_data.Values(names),
        /// Each data file's value as the story reads it now.
        data_values: bindings_data.Pointers(names),
        /// Where the data's schema differs from the bindings, after an init refused for it, or
        /// why `set_data` refused a document.
        diagnostic: kreate_data.Diagnostic,
        records: Records,
        /// The packs' bytes, which stay as long as the story may switch to them.
        packs: Packs,
        /// The pack of the language the story prints in, if it isn't the source's, in
        /// `pack_memory`, which holds one at a time.
        pack: Pack,
        pack_memory: []align(story_module.alignment_max) u8,

        /// Where the linked story's tables hold what the bindings name, in their order.
        const Records = struct {
            /// The externs' ascend.
            functions: [names.functions.len]u32,
            routines: [names.routines.len]u32,
            areas: [std.meta.fieldNames(Area).len]u32,

            fn locate(records: *Records, linked: *const Linked) error{BindingsDiffer}!void {
                try check_linked(&shapes, linked, &records.functions, &records.routines);
                try find_areas(linked, shapes.areas, &records.areas);
            }
        };

        /// The bytes of memory `init` needs for `linked`: the story's, what its data's
        /// strings and lists take, and room for the largest of the language packs. It refuses
        /// every story that `init` would as not the bindings' own, so a core that calls it when
        /// it loads the story hears of it there.
        pub fn memory_bytes(linked: *const Linked) error{BindingsDiffer}!u64 {
            return memory_bytes_with(linked, embedded_packs());
        }

        /// `memory_bytes` for `init_with`.
        // lint: allow recursion: it calls `Story.memory_bytes`, not one of these.
        pub fn memory_bytes_with(linked: *const Linked, packs: Packs) error{BindingsDiffer}!u64 {
            var records: Records = undefined;
            try records.locate(linked);
            var carver: Carver = .counting_only;
            _ = carver.take_aligned_bytes(Story.memory_bytes(linked));
            var diagnostic: kreate_data.Diagnostic = .{};
            _ = try bindings_data.read(names, linked, &carver, &diagnostic);
            _ = carver.take_aligned_bytes(bindings_languages.load_bytes_max(linked, &packs.values));
            return carver.used;
        }

        /// The packs that `kreate.addStory` embedded, of the linked story beside them.
        pub fn embedded_packs() Packs {
            return comptime bindings_languages.embedded(names);
        }

        /// Makes the story of `linked` in `memory`, `memory_bytes(linked)` long.
        pub fn init(
            bound: *Self,
            context: Context,
            linked: *const Linked,
            memory: []align(story_module.alignment_max) u8,
        ) Error!void {
            return bound.init_with(context, linked, embedded_packs(), memory);
        }

        /// `init` for a dev build, which linked the story itself: `packs` are those it made of
        /// the same files (`kreate.Packs`), and `memory` is `memory_bytes_with(linked, packs)`
        /// long.
        // lint: allow recursion: it calls `Story.init`, not one of these.
        pub fn init_with(
            bound: *Self,
            context: Context,
            linked: *const Linked,
            packs: Packs,
            memory: []align(story_module.alignment_max) u8,
        ) Error!void {
            bound.context = context;
            bound.diagnostic = .{};
            try bound.records.locate(linked);
            var carver: Carver = .init(memory);
            const story_memory = carver.take_aligned_bytes(Story.memory_bytes(linked));
            bound.data_shipped = try bindings_data.read(names, linked, &carver, &bound.diagnostic);
            bound.data_values = bindings_data.pointers_to(names, bound.data_shipped);
            bound.packs = packs;
            bound.pack_memory =
                carver.take_aligned_bytes(bindings_languages.load_bytes_max(linked, &packs.values));
            bound.story = try .init(linked, story_memory, .{
                .context = bound,
                .binds_function = binds_function,
                .call_function = call_function,
                .binds_routine = binds_routine,
                .call_routine = call_routine,
            });
        }

        pub const ReloadError = Error || Story.ReloadError;

        /// The bytes of memory `reload` onto `linked` needs, from the state as it is now. It
        /// refuses a story that isn't the bindings' own, as `memory_bytes` does.
        pub fn reload_memory_bytes(
            bound: *const Self,
            linked: *const Linked,
        ) error{ BindingsDiffer, StepPending }!u64 {
            return bound.reload_memory_bytes_with(linked, embedded_packs());
        }

        /// `reload_memory_bytes` for `reload_with`.
        // lint: allow recursion: it calls the story's `reload_memory_bytes`, not one of these.
        pub fn reload_memory_bytes_with(
            bound: *const Self,
            linked: *const Linked,
            packs: Packs,
        ) error{ BindingsDiffer, StepPending }!u64 {
            var records: Records = undefined;
            try records.locate(linked);
            var carver: Carver = .counting_only;
            _ = carver.take_aligned_bytes(try bound.story.reload_memory_bytes(linked));
            var diagnostic: kreate_data.Diagnostic = .{};
            _ = try bindings_data.read(names, linked, &carver, &diagnostic);
            // A replacement that fits stays, one that doesn't leaves its place unused.
            inline for (names.data) |file| {
                if (bound.replacement_of(file)) |document| {
                    _ = try bindings_data.read_replacement(
                        file,
                        linked,
                        document,
                        &carver,
                        &diagnostic,
                    );
                }
            }
            _ = carver.take_aligned_bytes(bindings_languages.load_bytes_max(linked, &packs.values));
            return carver.used;
        }

        /// The document that replaces the data file's own, if one does.
        fn replacement_of(
            bound: *const Self,
            comptime file: DataFile,
        ) ?*const kreate_data.document.Document {
            const index = bindings_data.find_file(bound.story.linked, file.path).?;
            if (!replacements.is_replaced(&bound.story, index)) return null;
            return &bound.story.documents[index].?.document;
        }

        /// `Story.reload` (§11.3.7): the data reads as `linked` holds it from then on, or as a
        /// replacement that still fits does. A story these bindings weren't written from is
        /// refused, as in `init`: the core's enums and types are compiled in. On an error
        /// this story plays on as it was.
        pub fn reload(
            bound: *Self,
            linked: *const Linked,
            memory: []align(story_module.alignment_max) u8,
            dropped: []Story.Dropped,
        ) ReloadError!Story.Reloaded {
            return bound.reload_with(linked, embedded_packs(), memory, dropped);
        }

        /// `reload` with the packs of `linked`, `memory` being `reload_memory_bytes_with(linked,
        /// packs)` long: the story goes on in its language. It is dropped, and reported, only
        /// if `packs` has none of it that fits.
        // lint: allow recursion: it calls the story's `reload`, not one of these.
        pub fn reload_with(
            bound: *Self,
            linked: *const Linked,
            packs: Packs,
            memory: []align(story_module.alignment_max) u8,
            dropped: []Story.Dropped,
        ) ReloadError!Story.Reloaded {
            var carver: Carver = .init(memory);
            const story_bytes = try bound.story.reload_memory_bytes(linked);
            const story_memory = carver.take_aligned_bytes(story_bytes);
            bound.diagnostic = .{};
            var records: Records = undefined;
            try records.locate(linked);
            const shipped = try bindings_data.read(names, linked, &carver, &bound.diagnostic);
            var values_new = bindings_data.pointers_to(names, shipped);
            var story_carver: Carver = .init(story_memory);
            const carried = reloads.carry(&bound.story, linked, &story_carver);
            inline for (names.data, 0..) |file, place| {
                const index = bindings_data.find_file(linked, file.path).?;
                const document = &carried.documents[index].?.document;
                if (document.nodes.ptr != linked.documents.reads[index].?.document.nodes.ptr) {
                    values_new[place] = try bindings_data.read_replacement(
                        file,
                        linked,
                        document,
                        &carver,
                        &bound.diagnostic,
                    );
                }
            }
            // The story asks the host while it loads, by the new records, and the host may
            // read the new data.
            const before = bound.*;
            errdefer {
                bound.records = before.records;
                bound.data_shipped = before.data_shipped;
                bound.data_values = before.data_values;
            }
            bound.records = records;
            bound.data_shipped = shipped;
            bound.data_values = values_new;
            const own_language = bound.language();
            var reloaded =
                try reloads.put(&bound.story, linked, &carried, &story_carver, dropped);
            // The old story read its pack until now.
            bound.packs = packs;
            bound.pack_memory =
                carver.take_aligned_bytes(bindings_languages.load_bytes_max(linked, &packs.values));
            if (reloaded.dropped_language) {
                if (bound.set_language(own_language)) |_| {
                    reloaded.dropped_language = false;
                } else |_| assert(bound.language() == source_language);
            }
            return reloaded;
        }

        const source_language: Language = @fromBackingInt(0);

        pub const LanguageError = languages.Error || compiler.pack_image.Fault || error{
            /// No pack of the language was given (`init_with`, `reload_with`).
            PackMissing,
        };

        /// Prints in `own_language` from now on (§10.5, §11.1.8), between steps or while the
        /// story idles. A menu that waits is offered anew; no state changes. A pack that is
        /// damaged leaves the story in the source language; another error, as it was.
        // lint: allow recursion: it calls the story's `set_language`, not itself.
        pub fn set_language(bound: *Self, own_language: Language) LanguageError!void {
            const pack = try bound.load_pack(own_language);
            return bound.story.set_language(pack);
        }

        /// The language the story prints in.
        // lint: allow recursion: it calls the story's `language`, not itself.
        pub fn language(bound: *const Self) Language {
            const code = bound.story.language() orelse return source_language;
            // `init` and `reload` checked the story's languages, and a pack is of one.
            return std.meta.stringToEnum(Language, code).?;
        }

        /// The packs, for a console's `language` (`kreate.Console`, §11.3.8).
        pub fn pack_source(bound: *Self) languages.PackSource {
            return .{ .context = bound, .find_pack = find_pack };
        }

        fn find_pack(context: *anyopaque, code: []const u8) ?*const Pack {
            const bound: *Self = @ptrCast(@alignCast(context));
            const own_language = std.meta.stringToEnum(Language, code) orelse return null;
            return bound.load_pack(own_language) catch null;
        }

        /// The pack of `own_language`, in the place of the one before, or null for the source
        /// language, which has none.
        fn load_pack(bound: *Self, own_language: Language) LanguageError!?*const Pack {
            if (own_language == source_language) return null;
            // The story reads the pack before until it is in the new one's language.
            try languages.check_moment(&bound.story);
            const bytes = bound.packs.get(own_language) orelse return error.PackMissing;
            const pack_image = compiler.pack_image;
            const linked = bound.story.linked;
            const size: usize = @intCast(try pack_image.load_memory_bytes(linked, bytes));
            assert(size <= bound.pack_memory.len);
            bound.pack = pack_image.load(linked, bytes, bound.pack_memory[0..size]) catch |fault| {
                if (fault == error.PackOfAnotherStory) return fault;
                try bound.story.set_language(null);
                return fault;
            };
            return &bound.pack;
        }

        pub const DataError = Error || Story.DataError;

        /// The bytes of memory `set_data` needs for the document `bytes` of `file`: the
        /// story's and what its value takes.
        // lint: allow recursion: it calls `Story.data_memory_bytes`, not itself.
        pub fn data_memory_bytes(comptime file: names.data_file, bytes: []const u8) u64 {
            var carver: Carver = .counting_only;
            _ = carver.take_aligned_bytes(Story.data_memory_bytes(bytes.len));
            const named = names.data[@backingInt(file)];
            _ = carver.take_aligned_bytes(bindings_data.replacement_bytes_max(named, bytes));
            return carver.used;
        }

        /// `Story.set_data` (§3.6.9): `data` and `text` read the document `bytes` from then
        /// on, as the story does. `memory`, `data_memory_bytes(file, bytes)` long, is the
        /// host's again once the file is replaced again or cleared. `diagnostic` says why a
        /// document is refused.
        pub fn set_data(
            bound: *Self,
            comptime file: names.data_file,
            bytes: []const u8,
            memory: []align(story_module.alignment_max) u8,
            lost: []Story.Lost,
        ) DataError!Story.Replaced {
            const place = @backingInt(file);
            const named = names.data[place];
            assert(memory.len >= data_memory_bytes(file, bytes));
            var carver: Carver = .init(memory);
            const story_memory = carver.take_aligned_bytes(Story.data_memory_bytes(bytes.len));
            const story = &bound.story;
            const diagnostic = &bound.diagnostic;
            const next = try replacements.read_next(
                story,
                named.path,
                bytes,
                story_memory,
                diagnostic,
            );
            const value = try bindings_data.read_replacement(
                named,
                story.linked,
                &next.read.document,
                &carver,
                diagnostic,
            );
            // The host may read the new data while the menu that waits is made again.
            const before = bound.data_values[place];
            bound.data_values[place] = value;
            errdefer bound.data_values[place] = before;
            return replacements.put(story, &next, lost);
        }

        /// `Story.translate_data`: what the texts of the replaced `file` are in the languages
        /// of `packs`. The core's own `data` keeps the file's words.
        // lint: allow recursion: it calls the story's `translate_data`, not itself.
        pub fn translate_data(
            bound: *Self,
            comptime file: names.data_file,
            packs: []const *const compiler.data_pack.DataPack,
        ) replacements.TranslateError!void {
            return bound.story.translate_data(names.data[@backingInt(file)].path, packs);
        }

        /// `Story.clear_data`: the shipped document of `file` stands again.
        // lint: allow recursion: it calls the story's `clear_data`, not itself.
        pub fn clear_data(
            bound: *Self,
            comptime file: names.data_file,
            lost: []Story.Lost,
        ) DataError!Story.Replaced {
            const place = @backingInt(file);
            const before = bound.data_values[place];
            bound.data_values[place] = &bound.data_shipped[place];
            errdefer bound.data_values[place] = before;
            return bound.story.clear_data(names.data[place].path, lost);
        }

        /// Names the loaded level (§8.9.1), or none for null.
        pub fn set_level(bound: *Self, level: ?names.level) Error!void {
            const path = if (level) |named| shapes.levels[@backingInt(named)] else null;
            return bound.story.set_level(path);
        }

        /// Starts a run in `area` (§11.1.1), its variables at their starting values.
        // lint: allow recursion: it calls the story's `start`, not itself.
        pub fn start(bound: *Self, area: Area) Error!void {
            return bound.story.start(bound.record_of(area), &.{}, &.{ .words = &.{} });
        }

        /// Whether a visit of `area` would play a cue (§8.7.3): for a core that picks among
        /// areas its data names.
        // lint: allow recursion: it calls the story's `would_play`, not itself.
        pub fn would_play(bound: *Self, area: Area) Error!bool {
            return bound.story.would_play(bound.record_of(area), &.{}, &.{ .words = &.{} });
        }

        /// As `start`, with variables of the area set: `start_with(.arrival, .{ .kind =
        /// .initOne(.rest) })`. One left null keeps its starting value.
        pub fn start_with(
            bound: *Self,
            comptime area: Area,
            settings: AreaSettings(area),
        ) Error!void {
            var given: GivenSettings(area) = undefined;
            const list = try given.fill(bound, settings);
            return bound.story.start(bound.record_of(area), list, &given.heap);
        }

        /// As `would_play`, with variables of the area set.
        pub fn would_play_with(
            bound: *Self,
            comptime area: Area,
            settings: AreaSettings(area),
        ) Error!bool {
            var given: GivenSettings(area) = undefined;
            const list = try given.fill(bound, settings);
            return bound.story.would_play(bound.record_of(area), list, &given.heap);
        }

        /// The variables of `area` a start may set, each optional.
        pub fn AreaSettings(comptime area: Area) type {
            return SettingsOf(names.area_settings, @tagName(area));
        }

        /// The area's record in the story's tables, for the story's own calls.
        pub fn record_of(bound: *const Self, area: Area) u32 {
            return bound.records.areas[@backingInt(area)];
        }

        /// `AreaSettings(area)` as the story takes them, in memory of its own.
        fn GivenSettings(comptime area: Area) type {
            const Fields = AreaSettings(area);
            const fields = @typeInfo(Fields).@"struct".field_names;
            return struct {
                words: [settings_words(Fields)]u64,
                heap: Heap,
                list: [fields.len]Setting,

                /// Made in place: the heap points at `words`.
                fn fill(
                    given: *@This(),
                    bound: *const Self,
                    settings: Fields,
                ) Error![]const Setting {
                    given.heap = .{ .words = &given.words };
                    var count: u32 = 0;
                    inline for (fields) |name| {
                        if (@field(settings, name)) |present| {
                            const value = try to_value(names, &bound.story, &given.heap, present);
                            given.list[count] = .{
                                .variable = try area_variable(
                                    bound.story.linked,
                                    bound.record_of(area),
                                    name,
                                    value,
                                ),
                                .value = value,
                            };
                            count += 1;
                        }
                    }
                    return given.list[0..count];
                }
            };
        }

        /// The data file `file` as the story holds it (§11.3.4.1), in its schema's types. Ask
        /// again after each step: a reload or `set_data` may replace it.
        pub fn data(
            bound: *const Self,
            comptime file: names.data_file,
        ) *const names.data[@backingInt(file)].type {
            return bound.data_values[@backingInt(file)];
        }

        /// The text `field` of the entry `key` of a data file, marked `kreate: text`:
        /// `text(.cards, .lantern_moth, .name)`. A keyed map's `key` may be any item of its
        /// enum, a struct's is a literal. An entry of a map in a field of the file's struct
        /// has the field before its item: `text(.cards, .{ .cards, .lantern_moth }, .name)`.
        /// It reads in the story's language, and stays until that changes, or the data does;
        /// `data` has the texts of the source language.
        pub fn text(
            bound: *const Self,
            comptime file: names.data_file,
            key: anytype,
            comptime field: @EnumLiteral(),
        ) bindings_data.TextOf(names.data[@backingInt(file)], @TypeOf(key), @tagName(field)) {
            const named = names.data[@backingInt(file)];
            const env = bound.story.starting.printing();
            const linked = bound.story.linked;
            const name = @tagName(field);
            const place = bindings_data.place_of(named, key);
            return bindings_data.translation_of(named, &env, linked, place, name) orelse
                bindings_data.text_of(named, bound.data(file), key, name);
        }

        /// The story's text templates by the bindings' names (§3.6.11), in its language and with
        /// its data as it reads it now: they render at any time, during a step too, and stay
        /// until a reload.
        // lint: allow recursion: it calls the story's `texts`, not itself.
        pub fn texts(bound: *const Self) Texts(names) {
            return .{ .named = bound.story.texts() };
        }

        /// Sends `talk(actor)` (§8.7.1): the player interacts with a character or a prop,
        /// `.{ .character = .@"fair.fenn" }`. During a run it waits for the run's end, unless
        /// it barks. Settings go with the story's own `talk`, as for `near` and `enter`.
        // lint: allow recursion: it calls the story's `talk`, not itself.
        pub fn talk(bound: *Self, actor: Actor) Error!story_module.Sent {
            return bound.story.talk(path_of(actor), .{});
        }

        /// As `talk`, but during a run the event is dropped, not queued (§8.7.5).
        pub fn talk_or_drop(bound: *Self, actor: Actor) Error!story_module.Sent {
            return bound.story.talk(path_of(actor), .{ .drop_if_busy = true });
        }

        /// Sends `near(character)`: the player comes near it.
        // lint: allow recursion: it calls the story's `near`, not itself.
        pub fn near(bound: *Self, character: Character) Error!story_module.Sent {
            return bound.story.near(path_of(.{ .character = character }), .{});
        }

        /// As `near`, but during a run the event is dropped, not queued (§8.7.5).
        pub fn near_or_drop(bound: *Self, character: Character) Error!story_module.Sent {
            const path = path_of(.{ .character = character });
            return bound.story.near(path, .{ .drop_if_busy = true });
        }

        /// Sends `enter(prop)`: the player enters its zone.
        // lint: allow recursion: it calls the story's `enter`, not itself.
        pub fn enter(bound: *Self, prop: Prop) Error!story_module.Sent {
            return bound.story.enter(path_of(.{ .prop = prop }), .{});
        }

        /// As `enter`, but during a run the event is dropped, not queued (§8.7.5).
        pub fn enter_or_drop(bound: *Self, prop: Prop) Error!story_module.Sent {
            return bound.story.enter(path_of(.{ .prop = prop }), .{ .drop_if_busy = true });
        }

        /// Sends `use(actor, item)`: the player uses the item on the actor, with the settings
        /// its event carries.
        pub fn use(
            bound: *Self,
            actor: Actor,
            comptime item: Item,
            settings: Settings(item),
        ) Error!story_module.Sent {
            return bound.send(.use, path_of(actor), item, settings, false);
        }

        /// As `use`, but during a run the event is dropped, not queued (§8.7.5).
        pub fn use_or_drop(
            bound: *Self,
            actor: Actor,
            comptime item: Item,
            settings: Settings(item),
        ) Error!story_module.Sent {
            return bound.send(.use, path_of(actor), item, settings, true);
        }

        fn path_of(actor: Actor) []const u8 {
            return switch (actor) {
                .character => |character| shapes.characters[@backingInt(character)],
                .prop => |prop| shapes.props[@backingInt(prop)],
            };
        }

        /// The settings `item`'s event carries (§3.6.5): none for most.
        pub fn Settings(comptime item: Item) type {
            return SettingsOf(names.event, @tagName(item));
        }

        /// Sends `happen(item)` with its settings (§8.7): during a run it waits for the
        /// run's end, unless it barks.
        pub fn happen(
            bound: *Self,
            comptime item: Item,
            settings: Settings(item),
        ) Error!story_module.Sent {
            return bound.send(.happen, null, item, settings, false);
        }

        /// As `happen`, but during a run the event is dropped, not queued (§8.7.5).
        pub fn happen_or_drop(
            bound: *Self,
            comptime item: Item,
            settings: Settings(item),
        ) Error!story_module.Sent {
            return bound.send(.happen, null, item, settings, true);
        }

        /// Sends `kind`, `use` with its actor or `happen` with none.
        // lint: allow recursion: it calls the story's `send`, not itself.
        fn send(
            bound: *Self,
            comptime kind: story_module.EventKind,
            actor: ?[]const u8,
            comptime item: Item,
            settings: Settings(item),
            drop_if_busy: bool,
        ) Error!story_module.Sent {
            const fields = @typeInfo(Settings(item)).@"struct".field_names;
            comptime assert(fields.len <= limits.settings_per_event_max);
            var words: [settings_words(Settings(item))]u64 = undefined;
            var heap: Heap = .{ .words = &words };
            var given: [fields.len]EventSetting = undefined;
            var count: u32 = 0;
            inline for (fields) |name| {
                // An optional setting left null isn't sent: its variable starts as written.
                const setting = @field(settings, name);
                const maybe: ?Given(@TypeOf(setting)) = setting;
                if (maybe) |present| {
                    given[count] = .{
                        .name = name,
                        .value = try to_value(names, &bound.story, &heap, present),
                    };
                    count += 1;
                }
            }
            assert(count <= fields.len);
            return bound.story.send(kind, actor, @tagName(item), .{
                .settings = given[0..count],
                .heap = &heap,
                .drop_if_busy = drop_if_busy,
            });
        }

        /// The arguments of the use that waits for `resume` (§8.6.4), if it is one of `routine`,
        /// each in its parameter's type, else null: a core that starts a fight between the
        /// steps reads which one, after a load too, with
        /// `const encounter, const rounds = bound.waiting_arguments(.fight) orelse ...`. They
        /// stand, a text's bytes too, until the step after `resume`.
        pub fn waiting_arguments(
            bound: *const Self,
            comptime routine: @EnumLiteral(),
        ) ?@Tuple(names.routines[routine_place(names, @tagName(routine))].parameters) {
            const waiting = bound.story.waiting_use() orelse return null;
            const place = comptime routine_place(names, @tagName(routine));
            return bound.typed(place, waiting.routine, waiting.arguments, waiting.heap);
        }

        /// The arguments of `call`, one of the `calls` of an option's `preview` (§11.1.12), if it
        /// is one of `routine`, each in its parameter's type, else null: a core that shows what
        /// a choice costs sums up its `bound.call_arguments(&preview, call, .lose_hp)`. A
        /// text's bytes are in the preview's memory.
        pub fn call_arguments(
            bound: *const Self,
            preview: *const story_module.Preview,
            call: story_module.PreviewCall,
            comptime routine: @EnumLiteral(),
        ) ?@Tuple(names.routines[routine_place(names, @tagName(routine))].parameters) {
            const place = comptime routine_place(names, @tagName(routine));
            return bound.typed(place, call.routine, call.arguments, &preview.heap);
        }

        /// `values_given` in the types of the routine at `place`, if `record` is that routine.
        fn typed(
            bound: *const Self,
            comptime place: u32,
            record: u32,
            values_given: []const Value,
            heap: *const Heap,
        ) ?@Tuple(names.routines[place].parameters) {
            if (record != bound.records.routines[place]) return null;
            const types = names.routines[place].parameters;
            var arguments: @Tuple(types) = undefined;
            assert(values_given.len == types.len);
            inline for (types, values_given[0..types.len], 0..) |T, value, index| {
                // The use, or the load that restored it, checked it against the parameter's
                // type, which is the bindings' own (`check_linked`); a preview's use did too.
                arguments[index] = from_value(names, T, value, heap) catch unreachable;
            }
            return arguments;
        }

        fn of(context: ?*anyopaque) *Self {
            return @ptrCast(@alignCast(context.?));
        }

        fn binds_function(context: ?*anyopaque, function: u32) bool {
            const place = place_of(&of(context).records.functions, function);
            inline for (names.functions, 0..) |named, index| {
                if (index == place) return @hasDecl(Host, named.path);
            }
            unreachable;
        }

        fn binds_routine(context: ?*anyopaque, routine: u32) bool {
            const place = place_of(&of(context).records.routines, routine);
            inline for (names.routines, 0..) |named, index| {
                if (index == place) return @hasDecl(Host, named.path);
            }
            unreachable;
        }

        fn call_function(
            context: ?*anyopaque,
            function: u32,
            arguments: []const Value,
            heap: *Heap,
        ) runtime.evaluate.Error!?Value {
            const bound = of(context);
            const place = place_of(&bound.records.functions, function);
            inline for (names.functions, 0..) |named, index| {
                if (comptime !@hasDecl(Host, named.path)) continue;
                if (index == place) {
                    const declared = @field(Host, named.path);
                    const given = try arguments_of(names, declared, bound.context, arguments, heap);
                    const result = @call(.auto, declared, given);
                    const maybe: ?Given(@TypeOf(result)) = result;
                    const present = maybe orelse return null;
                    return try to_value(names, &bound.story, heap, present);
                }
            }
            unreachable;
        }

        fn call_routine(
            context: ?*anyopaque,
            story: *Story,
            routine: u32,
            arguments: []const Value,
            heap: *const Heap,
        ) void {
            const bound = of(context);
            assert(story == &bound.story);
            const place = place_of(&bound.records.routines, routine);
            inline for (names.routines, 0..) |named, index| {
                if (comptime !@hasDecl(Host, named.path)) continue;
                if (index == place) {
                    const declared = @field(Host, named.path);
                    // The use checked its arguments against the parameters' types, which are
                    // the bindings' own (`check_linked`).
                    const given = arguments_of(
                        names,
                        declared,
                        bound.context,
                        arguments,
                        heap,
                    ) catch unreachable;
                    return @call(.auto, declared, given);
                }
            }
            unreachable;
        }
    };
}

/// Enough to walk 1024 externs, and every item of 64 enums.
const evaluation_quota = 10_000_000;

/// `T`, or the `T` of a `?T`.
fn Given(comptime T: type) type {
    return if (@typeInfo(T) == .optional) @typeInfo(T).optional.child else T;
}

/// The settings the case `name` of a `Union` carries: none for `void`.
fn SettingsOf(comptime Union: type, comptime name: []const u8) type {
    const Payload = @FieldType(Union, name);
    return if (Payload == void) struct {} else Payload;
}

/// The record of the variable `name` of the area of record `area`, which can hold `value`.
/// A reload may have brought an area whose variables are others than the bindings'.
fn area_variable(
    linked: *const Linked,
    area: u32,
    name: []const u8,
    value: Value,
) error{ NotAreaVariable, TypeMismatch }!u32 {
    const tree = &linked.tree;
    const variables = linked.tables.areas[area].variables;
    const records = linked.tables.variables[variables.start..][0..variables.count];
    for (records, variables.start..) |variable, record| {
        const declaration = tree.declarations[variable.declaration.to_int()];
        if (!std.mem.eql(u8, tree.strings.get(declaration.name), name)) continue;
        const kind = linked.variable_kinds[record];
        if (kind != .unknown and kind != state_module.kind_of(value)) return error.TypeMismatch;
        return @intCast(record);
    }
    return error.NotAreaVariable;
}

/// The place of `record` in `records`, ascending, which holds it.
fn place_of(records: []const u32, record: u32) u32 {
    var low: u32 = 0;
    var high: u32 = @intCast(records.len);
    // Halved each time: 32 halvings end any 32-bit range.
    for (0..32) |_| {
        if (high - low <= 1) break;
        const middle = low + (high - low) / 2;
        if (records[middle] <= record) low = middle else high = middle;
    }
    assert(records[low] == record);
    return low;
}

/// The heap words the texts and sets of `Settings` take at most.
fn settings_words(comptime Settings: type) u32 {
    comptime {
        var words: u32 = 0;
        for (@typeInfo(Settings).@"struct".field_types) |Field| {
            const T = Given(Field);
            words += switch (T) {
                i32, f32, bool => 0,
                []const u8 => values.words_for(limits.text_value_bytes_max),
                else => 1 + (std.meta.fieldNames(ItemOf(T)).len + 63) / 64,
            };
        }
        return words;
    }
}

/// `given` as the story holds it, its words in `heap`.
fn to_value(
    comptime names: Names,
    story: *const Story,
    heap: *Heap,
    given: anytype,
) runtime.evaluate.Error!Value {
    const T = @TypeOf(given);
    switch (T) {
        i32 => return .{ .whole = given },
        f32 => return .{ .decimal = given },
        bool => return .{ .truth = given },
        []const u8 => return heap.add_text(given),
        else => {},
    }
    const enums = story.starting.enums();
    const place = comptime enum_place(names, ItemOf(T));
    if (@typeInfo(T) == .@"enum") {
        return values.item(heap, enums, place, @intCast(@backingInt(given)));
    }
    if (given.count() == 0) return values.empty_set(heap);
    var builder: values.SetBuilder = .init(heap);
    const bitmap = try builder.part(place, enums.words(place));
    var items = given.iterator();
    while (items.next()) |item| {
        const bit: u32 = @intCast(@backingInt(item));
        bitmap[bit / 64] |= @as(u64, 1) << @intCast(bit % 64);
    }
    return builder.finish();
}

/// The arguments `function` is called with: the core's context, then each of `given`.
fn arguments_of(
    comptime names: Names,
    comptime function: anytype,
    context: anytype,
    given: []const Value,
    heap: *const Heap,
) error{TypeMismatch}!std.meta.ArgsTuple(@TypeOf(function)) {
    var arguments: std.meta.ArgsTuple(@TypeOf(function)) = undefined;
    comptime assert(arguments.len >= 1);
    assert(given.len == arguments.len - 1);
    arguments[0] = context;
    inline for (1..arguments.len) |index| {
        const T = @TypeOf(arguments[index]);
        arguments[index] = try from_value(names, T, given[index - 1], heap);
    }
    return arguments;
}

/// The argument `value` as a `T`: a text's bytes stay in `heap`, for the call only.
fn from_value(
    comptime names: Names,
    comptime T: type,
    value: Value,
    heap: *const Heap,
) error{TypeMismatch}!T {
    const Kind = std.meta.Tag(Value);
    const expected: Kind = switch (T) {
        u8, i8, u16, i16, i32 => .whole,
        f32 => .decimal,
        bool => .truth,
        []const u8 => .text,
        else => .set,
    };
    if (value != expected) return error.TypeMismatch;
    switch (T) {
        // It fits: the story checked the number against the range that `T` holds.
        u8, i8, u16, i16, i32 => return std.math.cast(T, value.whole) orelse
            error.TypeMismatch,
        f32 => return value.decimal,
        bool => return value.truth,
        []const u8 => return heap.text_bytes(value.text),
        else => {},
    }
    const place = values.place_of_item(heap, value.set, comptime enum_place(names, T)) orelse
        return error.TypeMismatch;
    return std.enums.fromInt(T, place) orelse error.TypeMismatch;
}

/// Whether `linked` is a story the bindings were written from, as far as they name it, with
/// each extern's record in `function_records` and `routine_records`.
fn check_linked(
    shapes: *const Shapes,
    linked: *const Linked,
    function_records: []u32,
    routine_records: []u32,
) error{BindingsDiffer}!void {
    assert(function_records.len == shapes.functions.len);
    assert(routine_records.len == shapes.routines.len);
    const tree = &linked.tree;
    var buffer: [limits.enums_max]u32 = undefined;
    const enums = try check_enums(shapes, linked, &buffer);
    for (shapes.levels) |level| {
        const id = tree.find_string(level) orelse return error.BindingsDiffer;
        const target = tree.find(tree.folder_namespace(0), id) orelse return error.BindingsDiffer;
        if (target.kind != .folder) return error.BindingsDiffer;
    }
    try check_actors(linked, .character, shapes.characters);
    try check_actors(linked, .prop, shapes.props);
    var functions: u32 = 0;
    for (linked.tables.functions, linked.function_kinds, 0..) |function, kind, record| {
        if (!function.flags.@"extern") continue;
        if (functions == shapes.functions.len) return error.BindingsDiffer;
        const shape = &shapes.functions[functions];
        if (shape.result != kind) return error.BindingsDiffer;
        const owner = function.declaration.to_int();
        try check_extern(shape, linked, owner, function.parameters_count, enums);
        function_records[functions] = @intCast(record);
        functions += 1;
    }
    var routines: u32 = 0;
    for (linked.tables.routines, 0..) |routine, record| {
        if (!routine.flags.@"extern") continue;
        if (routines == shapes.routines.len) return error.BindingsDiffer;
        const shape = &shapes.routines[routines];
        const owner = routine.declaration.to_int();
        try check_extern(shape, linked, owner, routine.parameters_count, enums);
        routine_records[routines] = @intCast(record);
        routines += 1;
    }
    try bindings_languages.check(linked, shapes.languages);
    if (functions != shapes.functions.len) return error.BindingsDiffer;
    if (routines != shapes.routines.len) return error.BindingsDiffer;
}

/// The enums of `linked` and their items are the bindings'.
pub fn check_items(comptime names: Names, linked: *const Linked) error{BindingsDiffer}!void {
    const shapes: Shapes = comptime .of(names);
    var buffer: [limits.enums_max]u32 = undefined;
    _ = try check_enums(&shapes, linked, &buffer);
}

/// The story's enums, by their places, in `buffer`: they and their items are the bindings'.
fn check_enums(
    shapes: *const Shapes,
    linked: *const Linked,
    buffer: *[limits.enums_max]u32,
) error{BindingsDiffer}![]const u32 {
    assert(shapes.enum_names.len == shapes.enum_items.len);
    const tree = &linked.tree;
    var enums: u32 = 0;
    for (tree.declarations, 0..) |declaration, index| {
        if (declaration.kind != .@"enum") continue;
        if (enums == shapes.enum_names.len) return error.BindingsDiffer;
        const name = tree.strings.get(declaration.name);
        if (!std.mem.eql(u8, name, shapes.enum_names[enums])) return error.BindingsDiffer;
        buffer[enums] = @intCast(index);
        enums += 1;
    }
    if (enums != shapes.enum_names.len) return error.BindingsDiffer;
    var counts: [limits.enums_max]u32 = @splat(0);
    for (tree.declarations) |declaration| {
        if (declaration.kind != .item) continue;
        // The linker keeps an item's scope an enum.
        const place = std.mem.findScalar(u32, buffer[0..enums], declaration.scope).?;
        const items = shapes.enum_items[place];
        if (counts[place] == items.len) return error.BindingsDiffer;
        const name = tree.strings.get(declaration.name);
        if (!std.mem.eql(u8, name, items[counts[place]])) return error.BindingsDiffer;
        counts[place] += 1;
    }
    for (shapes.enum_items, counts[0..enums]) |items, count| {
        if (items.len != count) return error.BindingsDiffer;
    }
    return buffer[0..enums];
}

/// The story's characters or props, by `kind`, are the bindings', in the same order.
fn check_actors(
    linked: *const Linked,
    kind: compiler.unit.DeclarationKind,
    actors: []const [:0]const u8,
) error{BindingsDiffer}!void {
    assert(kind == .character or kind == .prop);
    var count: u32 = 0;
    for (linked.tree.declarations, 0..) |declaration, index| {
        if (declaration.kind != kind) continue;
        if (count == actors.len) return error.BindingsDiffer;
        try check_path(linked, @intCast(index), actors[count]);
        count += 1;
    }
    if (count != actors.len) return error.BindingsDiffer;
}

/// The record of each of `paths`, areas of the story, in `records`. The story may have more:
/// one that gains an area plays on by the bindings it was built with.
fn find_areas(
    linked: *const Linked,
    paths: []const [:0]const u8,
    records: []u32,
) error{BindingsDiffer}!void {
    assert(records.len == paths.len);
    const areas = linked.tables.areas;
    for (paths, records) |path, *record| {
        const target = compiler.story_resolve.find_path(&linked.tree, path) orelse
            return error.BindingsDiffer;
        if (target.kind != .declaration) return error.BindingsDiffer;
        for (areas, 0..) |area, place| {
            if (area.declaration.to_int() != target.index) continue;
            record.* = @intCast(place);
            break;
        } else return error.BindingsDiffer;
    }
}

/// The declaration's path is `expected`.
fn check_path(
    linked: *const Linked,
    declaration: u32,
    expected: []const u8,
) error{BindingsDiffer}!void {
    var buffer: [Path.bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    const path: Path = .of(&linked.tree, declaration);
    // A path fits `Path.bytes_max`.
    path.write(&linked.tree, &writer) catch unreachable;
    if (!std.mem.eql(u8, writer.buffered(), expected)) return error.BindingsDiffer;
}

fn check_extern(
    shape: *const ExternShape,
    linked: *const Linked,
    owner: u32,
    parameters_count: u32,
    enums: []const u32,
) error{BindingsDiffer}!void {
    assert(owner + parameters_count < linked.tree.declarations.len);
    try check_path(linked, owner, shape.path);
    if (shape.parameters.len != parameters_count) return error.BindingsDiffer;
    // Its parameters are the declarations right after it.
    const types = linked.parameter_types[owner + 1 ..][0..parameters_count];
    for (types, shape.parameters) |declared, parameter| {
        if (declared.kind_of() != parameter.kind) return error.BindingsDiffer;
        if (declared.range.word() != parameter.word) return error.BindingsDiffer;
        if (parameter.kind != .set) continue;
        if (declared.enum_declaration != enums[parameter.enum_place]) return error.BindingsDiffer;
    }
}

/// What keeps `Host` from being the host of the story `names` names, or null: a `pub`
/// function no extern has the name of, or one of other types, then, for strict bindings, the
/// externs it lacks. Every other declaration is the core's own.
pub fn mistake(
    comptime names: Names,
    comptime Context: type,
    comptime Host: type,
) ?[]const u8 {
    @setEvalBranchQuota(evaluation_quota);
    comptime {
        for (std.meta.declarations(Host)) |name| {
            const declared = @TypeOf(@field(Host, name));
            if (@typeInfo(declared) != .@"fn") continue;
            for (names.functions) |function| {
                if (!std.mem.eql(u8, function.path, name)) continue;
                const types = parameters_text(Context, function.parameters);
                if (takes(declared, Context, function.parameters) and
                    returns(declared, function.result)) break;
                return "Host." ++ name ++ " is a " ++ @typeName(declared) ++
                    ": the story's extern function takes " ++ types ++ " and returns " ++
                    @typeName(function.result) ++ ", or ?" ++ @typeName(function.result) ++
                    " to let its fallback run";
            } else for (names.routines) |routine| {
                if (!std.mem.eql(u8, routine.path, name)) continue;
                if (takes(declared, Context, routine.parameters) and
                    ReturnOf(declared) == void) break;
                return "Host." ++ name ++ " is a " ++ @typeName(declared) ++
                    ": the story's extern routine takes " ++
                    parameters_text(Context, routine.parameters) ++ " and returns void";
            } else return "Host." ++ name ++
                " names no extern function or routine of the story";
        }
        return if (names.strict) unbound(names, Host) else null;
    }
}

/// The externs `Host` declares no function for, all in one message, or null.
fn unbound(comptime names: Names, comptime Host: type) ?[]const u8 {
    comptime {
        var text: []const u8 = "";
        for (names.functions) |function| {
            if (@hasDecl(Host, function.path)) continue;
            text = text ++ "\n    extern function " ++ function.path;
        }
        for (names.routines) |routine| {
            if (@hasDecl(Host, routine.path)) continue;
            text = text ++ "\n    extern routine " ++ routine.path;
        }
        if (text.len == 0) return null;
        return "a strict build needs a function in Host for each extern of the story; " ++
            "it lacks:" ++ text;
    }
}

/// `(*Game, i32)`.
fn parameters_text(comptime Context: type, comptime types: []const type) []const u8 {
    comptime {
        var text: []const u8 = "(" ++ @typeName(Context);
        for (types) |T| text = text ++ ", " ++ @typeName(T);
        return text ++ ")";
    }
}

fn takes(comptime F: type, comptime Context: type, comptime types: []const type) bool {
    comptime {
        const given = @typeInfo(F).@"fn".param_types;
        if (given.len != types.len + 1 or given[0] != Context) return false;
        for (given[1..], types) |T, expected| if (T != expected) return false;
        return true;
    }
}

fn ReturnOf(comptime F: type) ?type {
    return @typeInfo(F).@"fn".return_type;
}

/// Whether `F` returns a `Result`, or a `?Result`; for items, one item will do.
fn returns(comptime F: type, comptime Result: type) bool {
    comptime {
        const T = Given(ReturnOf(F) orelse return false);
        if (T == Result) return true;
        const plain = switch (Result) {
            i32, f32, bool, []const u8 => true,
            else => false,
        };
        return !plain and T == ItemOf(Result);
    }
}
