//! plugin_sketch.zig: the main classes of the kreate GDExtension, as a gdzig sketch.
//! Not compiled; no plugin exists. Registry, createClass, addProperty, addSignal,
//! addMethod, addCallbacks and `.level` follow gdzig's example at commit 73185b5. Lines
//! marked `unsure` guess at names gdzig doesn't show (virtuals of engine classes, the
//! editor-plugin call). `kreate` is the Zig runtime: compiler, story, state, all static.
//! Left out: KreateWatch, KreateStory, KreateDock, the inspector and debugger plugins,
//! and the helpers parse_id, runtime, story_folder, previous_import.

const std = @import("std");
const assert = std.debug.assert;
const godot = @import("godot");
const Registry = godot.extension.Registry;
const kreate = @import("kreate");
const String = godot.builtin.String;

pub fn register(r: *Registry) void {
    r.addModule(KreateActor);
    r.addModule(KreateTalk);
    r.addModule(editor); // classes at the editor level, and the plugin itself
}

/// Child of an NPC: "this node is that character". Registers itself with the
/// runtime singleton while it is in the tree, so a spoken line finds it by ID.
pub const KreateActor = struct {
    base: *godot.class.Node,
    character_id: String, // "7AFEW"
    character_path: String, // last known path, for messages only
    bubble_anchor: godot.builtin.NodePath,
    animation_player: godot.builtin.NodePath,
    voice_player: godot.builtin.NodePath,
    cue_animations: godot.builtin.Dictionary, // cue name -> animation name

    /// A spoken line reached this actor: text, cue, line ID, tags.
    pub const Spoke = struct { line: godot.builtin.Dictionary };
    /// A host routine whose first argument is this character.
    pub const Acted = struct { routine: StringName, args: godot.builtin.Array };

    pub fn register(r: *Registry) void {
        const class = r.createClass(KreateActor, r.allocator, .auto);
        class.addProperty("character_id", .auto);
        class.addProperty("character_path", .auto);
        class.addProperty("bubble_anchor", .auto);
        class.addProperty("animation_player", .auto);
        class.addProperty("voice_player", .auto);
        class.addProperty("cue_animations", .auto);
        class.addSignal(Spoke);
        class.addSignal(Acted);
    }

    pub fn _enterTree(self: *KreateActor) void {
        if (godot.class.Engine.isEditorHint()) return;
        const id = parse_id(&self.character_id) orelse return; // warned in the editor
        runtime().actor_attach(id, self) catch |err| switch (err) {
            // Two nodes claim one character in this scene: the first stays.
            error.ActorTaken => godot.pushError("kreate: second actor for {s}", .{id}),
        };
    }

    pub fn _exitTree(self: *KreateActor) void {
        if (godot.class.Engine.isEditorHint()) return;
        runtime().actor_detach(parse_id(&self.character_id) orelse return, self);
    }
};

/// Child of an NPC, a zone or a sign: "this node starts that conversation".
pub const KreateTalk = struct {
    base: *godot.class.Node,
    entry_id: String, // "3HN0M", a public area
    entry_path: String,
    start_on: StartOn = .click,
    player_group: StringName,

    pub const StartOn = enum(u8) { click = 0, body_entered = 1, interact = 2, code_only = 3 };
    pub const Started = struct {};
    pub const Ended = struct {};

    pub fn register(r: *Registry) void {
        const class = r.createClass(KreateTalk, r.allocator, .auto);
        class.addProperty("entry_id", .auto);
        class.addProperty("entry_path", .auto);
        class.addProperty("start_on", .auto);
        class.addProperty("player_group", .auto);
        class.addMethod("talk", .auto);
        class.addSignal(Started);
        class.addSignal(Ended);
    }

    /// Starts the entry unless a conversation runs. Connected by _ready to the
    /// parent's input_event or body_entered, per `start_on`.
    pub fn talk(self: *KreateTalk) bool {
        const id = parse_id(&self.entry_id) orelse return false;
        const story = runtime();
        if (story.running()) return false;
        story.start(id) catch return false; // not public any more: shown in the editor
        assert(story.running());
        return true;
    }
};

/// Editor-level classes: the importer, the inspector plugin, the dock, the plugin.
const editor = struct {
    pub fn register(r: *Registry) void {
        r.addClass(KreateImporter, r.allocator, .{ .level = .editor });
        r.addClass(KreateEditorPlugin, r.allocator, .{ .level = .editor });
        r.addCallbacks(editor, .{}, .{ .enter = &enter });
    }

    fn enter(_: *editor, level: godot.extension.InitializationLevel) void {
        if (level != .editor) return;
        // `editor_add_plugin` (GDExtension, 4.1+). unsure: gdzig's name for it.
        const name: StringName = .fromLatin1("KreateEditorPlugin", true);
        godot.raw.editorAddPlugin(&name);
    }
};

/// EditorImportPlugin for .krt/.kreate. story.krt compiles its whole folder into a
/// KreateStory; any other .krt imports as a stub that names its story.
const KreateImporter = struct {
    base: *godot.class.EditorImportPlugin,

    pub fn _getRecognizedExtensions(_: *KreateImporter) godot.builtin.PackedStringArray {
        return .fromSlice(&.{ "krt", "kreate" }); // unsure: constructor name
    }

    // The last three: options, platform_variants, gen_files.
    pub fn _import(_: *KreateImporter, source: String, save_path: String,
        _: godot.builtin.Dictionary, _: godot.builtin.Array, _: godot.builtin.Array,
    ) godot.global.Error {
        var compiler: kreate.Compiler = .{}; // fixed buffers, no allocation after init
        const result = compiler.compile_folder(story_folder(source));
        // On errors: the last good program plus the diagnostics, so the lists stay.
        const story = KreateStory.from(result, previous_import(save_path));
        assert(story.ids_count <= kreate.limits.public_declarations_max);
        return godot.class.ResourceSaver.save(story, save_path.concat(".res"));
    }
};

/// Adds the dock (EditorDock, experimental in 4.7) and the other plugins.
const KreateEditorPlugin = struct {
    base: *godot.class.EditorPlugin,
    dock: *KreateDock,

    pub fn _enterTree(self: *KreateEditorPlugin) void {
        self.base.addImportPlugin(importer(), .{});
        self.base.addInspectorPlugin(inspector());
        self.base.addDebuggerPlugin(debugger());
        self.dock.base.setDefaultSlot(.dock_slot_left_br); // unsure: enum spelling
        self.base.addDock(self.dock.base);
    }
};
