//! Sketch, never compiled: import, link, actors and events for round 5 (DRAFT.md §4). gdzig
//! style as in its example (createClass, addMethod, addSignal, `_camelCase` virtuals); other
//! binding names are guesses. Overriding editor virtuals from Zig is unproven in gdzig (needs
//! a spike; DRAFT.md §4.5 has the GDScript fallback). `kreate` is the compiler and runtime.

// --- Import: one .krt file in, one KreateUnit out. No file depends on another. -------------
/// EditorImportPlugin for `.krt`. A unit is the file's tokens, AST and per-file IR (like
/// Zig's ZIR): declarations, unresolved references, diagnostics. The link resolves names.
pub const KreateUnitImporter = struct {
    base: *EditorImportPlugin,
    const Self = KreateUnitImporter; // _getVisibleName, presets and options: omitted
    pub fn _getImporterName(_: *const Self) String { return .fromLatin1("kreate.unit"); }
    pub fn _getRecognizedExtensions(_: *const Self) PackedStringArray { return .of("krt"); }
    pub fn _getSaveExtension(_: *const Self) String { return .fromLatin1("res"); }
    pub fn _getResourceType(_: *const Self) String { return .fromLatin1("KreateUnit"); }
    pub fn _canImportThreaded(_: *const Self) bool { return true; } // pure: one file in

    pub fn _import(self: *const Self, source_file: String, save_path: String,
        options: Dictionary, platform_variants: TypedArray(String), gen_files: TypedArray(String),
    ) Error {
        _ = .{ self, options, platform_variants, gen_files };
        // 1 MiB per file; the real importer takes one of a fixed pool, one per thread.
        var source: [kreate.limits.file_bytes_max]u8 = undefined;
        const length = readFile(source_file, &source) catch return .err_file_cant_read;
        assert(length <= source.len);
        var unit: kreate.Unit = .{}; // fixed buffers sized by kreate.limits
        kreate.unit.build(&unit, source[0..length]); // tokenize, parse, AstGen; never fails
        assert(unit.diagnostic_count <= kreate.limits.diagnostics_per_file_max);
        // A unit with errors is still saved: the link reports them, keeps the last good story.
        const resource = KreateUnit.create(unit.bytes());
        return ResourceSaver.save(resource, save_path.concat(".res"));
    }
};

// --- Link: every unit of the story into one program, in memory. ---------------------------
/// Run by the editor plugin on `EditorFileSystem.resources_reimported` (and
/// `filesystem_changed`, for deletes) and by the director at game start. Walks the story
/// folder with `ResourceLoader.list_directory` (explicit stack), skips `l10n/`, resolves names
/// across units: paths, `with`, `go`, `on` lists, speakers. Cross-file errors appear here.
pub fn link(story: *kreate.Story, root: String) kreate.LinkResult {
    var folders: [kreate.limits.folder_depth_max * kreate.limits.folders_per_level_max]String =
        undefined;
    var folder_count: u32 = 1;
    folders[0] = root; // story.reset() first (omitted)
    while (folder_count > 0) {
        folder_count -= 1;
        const folder = folders[folder_count];
        const entries = ResourceLoader.listDirectory(folder);
        for (entries.slice()) |entry| {
            if (entry.endsWith("/")) {
                if (folder.equals(root) and entry.equals("l10n/")) continue; // translations
                if (folder_count == folders.len) return .too_many_folders; // reported
                folders[folder_count] = folder.pathJoin(entry);
                folder_count += 1;
            } else if (entry.endsWith(".krt") or entry.endsWith(".kreate")) {
                const path = folder.pathJoin(entry);
                const unit = ResourceLoader.load(path, "KreateUnit") orelse return .unit_missing;
                story.addUnit(KreateUnit.bytesOf(unit)) catch return .too_many_files; // 1024
            }
        }
    }
    assert(story.unit_count <= kreate.limits.files_max);
    return story.resolve(); // .ok, or .errors with every diagnostic and its file:line:col
}

// --- The director: the autoload `Kreate`, the runtime and its static state. ---------------
pub const KreateDirector = struct {
    base: *Node,
    story: kreate.Story = .{},
    runtime: kreate.Runtime = .{}, // statically sized at startup from the story's limits
    /// Per actor (characters and props, at most 256), its node in the current scene, as an
    /// ObjectId, never a pointer: a node freed mid-conversation resolves to null.
    actor_node: [kreate.limits.actors_max]ObjectId = @splat(.none),

    pub fn register(r: *Registry) void {
        const class = r.createClass(KreateDirector, r.allocator, .auto);
        inline for (.{ "talk", "use", "send", "start", "pick", "get_value", "set_value",
            "save_state", "load_state", "answering" }) |name| class.addMethod(name, .auto);
        inline for (.{ RunStarted, Line, Bark, Options, HostCall, RunFinished, Unanswered })
            |Signal| class.addSignal(Signal);
    }

    pub const RunStarted = struct { area: String, event: StringName };
    /// speaker is null for narration, an offstage character or a missing node.
    pub const Line = struct { speaker: ?*Node, character: StringName, cue: StringName,
        text: String, line_id: StringName };
    pub const Bark = Line;
    pub const Options = struct { titles: PackedStringArray };
    pub const HostCall = struct { routine: StringName, arguments: Array };
    pub const RunFinished = struct { area: String };
    pub const Unanswered = struct { event: StringName, actor: StringName, item: StringName };

    /// SceneTree.scene_changed: find each actor's group in the new scene.
    pub fn resolveActors(self: *KreateDirector) void {
        const tree = self.base.getTree().?;
        assert(self.story.actor_count <= kreate.limits.actors_max);
        var actor: u32 = 0;
        while (actor < self.story.actor_count) : (actor += 1) {
            const nodes = tree.getNodesInGroup(self.story.actorHandle(actor));
            self.actor_node[actor] = if (nodes.size() > 0) nodes.get(0).objectId() else .none;
            if (nodes.size() > 1) pushError("{s}: {d} nodes in group {s}, using the first",
                .{ self.story.actorSource(actor), nodes.size(), self.story.actorHandle(actor) });
            if (nodes.size() > 0) self.connectZones(actor, nodes.get(0));
        }
        assert(actor == self.story.actor_count);
    }

    /// The game's interact code calls `Kreate.talk(node)`; a child collider counts (actorOf).
    pub fn talk(self: *KreateDirector, node: *Node) i64 {
        const actor = self.actorOf(node) orelse return @intFromEnum(kreate.Answer.no_actor);
        return self.dispatch(self.story.builtin_events.talk, actor, null);
    }

    /// `send(event, node, item)`: custom events from game code; `use` and the zones go here.
    pub fn send(self: *KreateDirector, event: StringName, node: ?*Node, item: StringName) i64 {
        const event_index = self.story.eventByPath(event) orelse return self.unknown(event);
        const actor = if (node) |n| self.actorOf(n) else null;
        const item_index = self.story.itemByName(event_index, item); // null: none or unknown
        return self.dispatch(event_index, actor, item_index);
    }

    /// C's rule: build the answer pile (actor+item, actor+kind, any+item, any+kind), start
    /// the first area that would draw a card; a bark plays one card and never waits.
    fn dispatch(self: *KreateDirector, event: u32, actor: ?u32, item: ?u32) i64 {
        assert(event < self.story.event_count);
        const answer = self.runtime.send(event, actor, item); // busy: non-bark while running
        switch (answer) {
            .started, .barked => self.drain(),
            .unanswered => self.base.emit(Unanswered, self.story.describe(event, actor, item))
                catch {},
            .busy, .unknown_event, .no_actor => {},
        }
        return @intFromEnum(answer);
    }

    /// Hands the run's output to the UI until it waits for a pick or finishes.
    fn drain(self: *KreateDirector) void {
        var outputs: u32 = 0;
        while (self.runtime.nextOutput()) |output| : (outputs += 1) {
            assert(outputs < kreate.limits.outputs_per_step_max);
            switch (output) {
                .line => |line| self.base.emit(Line, self.lineSignal(line)) catch {},
                .bark => |line| self.base.emit(Bark, self.lineSignal(line)) catch {},
                .options => |o| self.base.emit(Options, .{ .titles = o.titles() }) catch {},
                .host_call => |call| self.base.emit(HostCall, call.toGodot()) catch {},
                .finished => |area| self.base.emit(RunFinished, .{ .area = area }) catch {},
            }
        }
    }

    fn lineSignal(self: *const KreateDirector, line: kreate.Line) Line {
        const speaker: ?*Node = if (self.story.actorOfCharacter(line.character)) |actor|
            instanceFromId(Node, self.actor_node[actor]) // null: missing or freed
        else
            null; // narration or an offstage character
        return .{ .speaker = speaker, .character = line.characterPath(), .cue = line.cueName(),
            .text = line.text(), .line_id = line.idName() };
    }

    /// The node or one of its 16 nearest ancestors in an actor's group.
    fn actorOf(self: *const KreateDirector, node: *Node) ?u32 {
        var current: ?*Node = node;
        var depth: u32 = 0;
        while (current) |n| : (depth += 1) {
            if (depth == 16) return null;
            if (self.story.actorByNode(&self.actor_node, n.objectId())) |actor| return actor;
            current = n.getParent();
        }
        return null;
    }

    // Omitted: connectZones (a prop that is an Area2D/3D sends enter(prop) on body_entered; a
    // kreate_near child of an actor's node sends near(actor); both filter by player group),
    // unknown (push_error once, returns Answer.unknown_event), use, pick, start, get/set_value,
    // save_state, load_state (Screenplay+'s state and waiting asks), answering (peek).
};

const std = @import("std");
const assert = std.debug.assert;
const kreate = @import("kreate");
const godot = @import("godot");
const Registry = godot.extension.Registry;
const Node = godot.class.Node;
const EditorImportPlugin = godot.class.EditorImportPlugin;
const ResourceLoader = godot.class.ResourceLoader; // singleton calls: guessed form
const ResourceSaver = godot.class.ResourceSaver;
const b = godot.builtin;
const String = b.String;
const StringName = b.StringName;
const Array = b.Array;
const Dictionary = b.Dictionary;
const PackedStringArray = b.PackedStringArray;
// Guesses: TypedArray, Error, ObjectId, instanceFromId, pushError.
const TypedArray = b.TypedArray;
const Error = godot.global.Error;
const ObjectId = godot.ObjectId;
const instanceFromId = godot.instanceFromId;
const pushError = godot.pushError;
const KreateUnit = @import("unit.zig").KreateUnit; // Resource holding a PackedByteArray
const readFile = @import("file.zig").read; // FileAccess, bounded
