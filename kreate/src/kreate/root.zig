//! kreate for a host: plays a linked story (spec §8, §11.1, §11.3). A Zig core imports this
//! module as `kreate`, links a story from its files or loads one that `kreate build` linked,
//! and makes a `Story` from it: its state, what a run prints and offers, events, saves,
//! reloads and data replacements are the story's calls (story.zig).

const compiler = @import("compiler");
const runtime = @import("runtime");

pub const Story = @import("story.zig").Story;
pub const Host = @import("host.zig").Host;
pub const observer = @import("observer.zig");
/// A variable's, an argument's or a data value, its text or set with its words in a heap.
pub const Value = runtime.values.Value;
pub const Heap = runtime.values.Heap;
pub const Linked = compiler.story_linked.Linked;
/// What a line's `line_id` is, for the name of its voice take (§10.4).
pub const LineId = compiler.line_lock.Id;
/// A linked story's text templates, rendered with no story running (§11.1.11).
pub const Texts = texts_module.Texts;
pub const TextsError = texts_module.Error;
pub const TextSlot = texts_module.Slot;
pub const Rendered = texts_module.Rendered;
const texts_module = @import("texts.zig");
pub const File = link_module.File;
pub const Linking = link_module.Linking;
pub const link = link_module.link;
/// The alignment of the memory `link` and `Story.init` take.
pub const alignment_max = link_module.alignment_max;
pub const link_memory_bytes_before_link = link_module.memory_bytes_before_link;
const link_module = @import("link.zig");
/// A linked story's language packs, made from its catalogs (§10.5): for tools and dev builds.
pub const Packs = packs_module.Packs;
pub const PackError = packs_module.Error;
pub const PackRemark = packs_module.Remark;
const packs_module = @import("packs.zig");
/// Loads a linked story from an image `kreate build` wrote, in `load_memory_bytes` bytes of
/// memory. `load_trusted` checks less in a release build: for the image this build embeds.
pub const load = compiler.linked_image.load;
pub const load_trusted = compiler.linked_image.load_trusted;
pub const load_memory_bytes = compiler.linked_image.load_memory_bytes;
/// Loads a language pack of a linked story, from bytes `kreate build` or `Packs` made, in
/// `pack_memory_bytes` bytes of memory (§10.5), for `Story.set_language`.
pub const load_pack = compiler.pack_image.load;
pub const pack_memory_bytes = compiler.pack_image.load_memory_bytes;
pub const Pack = compiler.pack_image.Pack;
pub const PackFault = compiler.pack_image.Fault;
/// A story with its packs and its cast in one file (§11.4.8), from bytes that `kreate build`
/// wrote: `Bundle.load`, or `Bundle.load_trusted` for the bundle that this build embeds, in
/// `Bundle.memory_bytes` bytes of memory.
pub const Bundle = compiler.bundle.Bundle;
pub const BundleFault = compiler.bundle.Fault;
/// Which entry of a bundle a fault is of.
pub const BundleDiagnostic = compiler.bundle.Diagnostic;
/// The translations of a mod's data files in one file (§3.6.9, §11.4.8), from bytes that `kreate
/// build --mod` wrote: `ModBundle.load`, in `ModBundle.memory_bytes` bytes of memory. Its packs
/// are what `Story.translate_data` takes.
pub const ModBundle = compiler.bundle_mod.ModBundle;
pub const ModBundleFault = compiler.bundle_mod.Fault;
/// One language of them, and how one alone is loaded, from the bytes of a pack.
pub const DataPack = compiler.data_pack.DataPack;
pub const load_data_pack = compiler.data_pack.load;
pub const data_pack_memory_bytes = compiler.data_pack.load_memory_bytes;
pub const DataPackFault = compiler.data_pack.Fault;
/// Per area its cues, options and answer lines with their places in the sources, for a board
/// or a debugger (§11.1.6): `kreate.cue_table.Table{ .linked = linked }`.
pub const cue_table = compiler.story_cue_table;
/// What each answer line listens for, and the console's command that sends it.
pub const answer_calls = @import("answer_calls.zig");
/// What the file `kreate bind --zig` writes is made of (§11.3.3).
pub const bindings = @import("bindings.zig");
/// A story's files as they are saved, for a dev build that links its story itself (§11.3.7).
pub const Watcher = @import("watcher.zig").Watcher;
pub const WatcherChange = @import("watcher.zig").Change;
pub const WatcherError = @import("watcher.zig").Error;
pub const WatcherOptions = @import("watcher.zig").Options;
/// A dev build's console over a local socket (§11.3.8).
pub const Console = @import("console_server.zig").Console;
pub const ConsoleActed = @import("console_server.zig").Acted;
pub const ConsoleError = @import("console_server.zig").Error;
/// Every take of the story's lines in a language (§10.6), for the actors' lists.
pub const voice = @import("voice.zig");
pub const state = @import("state.zig");
pub const environment = @import("environment.zig");
pub const places = @import("places.zig");
pub const streams = @import("streams.zig");
pub const output = @import("output.zig");
pub const run = @import("run.zig");
pub const options = @import("options.zig");
pub const rows = @import("rows.zig");
pub const variations = @import("variations.zig");
pub const trials = @import("trials.zig");
pub const preview = @import("preview.zig");
pub const events = @import("events.zig");
pub const resets = @import("resets.zig");
pub const saves = @import("saves.zig");
pub const loads = @import("loads.zig");
pub const reloads = @import("reloads.zig");
pub const replacements = @import("replacements.zig");
pub const reads = @import("reads.zig");
pub const languages = @import("languages.zig");
/// Where a story test or a console finds the pack of a language.
pub const PackSource = languages.PackSource;
/// Which way a language is written: `story.direction()`.
pub const Direction = languages.Direction;
/// Story tests (§11.2), read, checked and run a command at a time: `kreate test`'s and the
/// console's.
pub const krtest_read = @import("krtest_read.zig");
pub const krtest_check = @import("krtest_check.zig");
pub const krtest_run = @import("krtest_run.zig");
/// A line of text in, a command on a playing story, and what it did as text (§11.4.3).
pub const console = @import("console.zig");
/// The commands that acted since a story was fresh, played again on a fresh one (§11.4.5).
pub const session = @import("session.zig");
pub const console_replay = @import("console_replay.zig");
pub const page = @import("page.zig");
/// Expressions that a tool asks of a story that plays (§11.4.6).
pub const expressions = @import("expressions.zig");
/// Writes a declaration's type, one of `Linking.types`, in words: `a whole number`.
pub const write_type = compiler.story_operands.write_type;
/// Why `Story.set_data` refused a document.
pub const Diagnostic = @import("kreate_data").Diagnostic;
pub const sample_testing = @import("sample_testing.zig");

test {
    _ = state;
    _ = environment;
    _ = places;
    _ = streams;
    _ = output;
    _ = voice;
    _ = @import("tours.zig");
    _ = @import("voice_test.zig");
    _ = run;
    _ = options;
    _ = rows;
    _ = variations;
    _ = trials;
    _ = events;
    _ = resets;
    _ = saves;
    _ = loads;
    _ = reloads;
    _ = reads;
    _ = languages;
    _ = @import("language_data_test.zig");
    _ = @import("set_language_test.zig");
    _ = @import("translate_data_test.zig");
    _ = @import("texts_test.zig");
    _ = @import("expressions_test.zig");
    _ = @import("texts_language_test.zig");
    _ = replacements;
    _ = bindings;
    _ = @import("bindings_test.zig");
    _ = @import("bindings_texts_test.zig");
    _ = @import("bindings_maps_test.zig");
    _ = @import("bindings_places_test.zig");
    _ = @import("bindings_trials_test.zig");
    _ = @import("bindings_waiting_test.zig");
    _ = @import("bindings_preview_test.zig");
    _ = link_module;
    _ = @import("link_test.zig");
    _ = packs_module;
    _ = @import("packs_test.zig");
    _ = @import("bundle_test.zig");
    _ = @import("story.zig");
    _ = observer;
    _ = @import("observer_test.zig");
    _ = @import("story_test.zig");
    _ = @import("environment_test.zig");
    _ = @import("output_test.zig");
    _ = @import("run_test.zig");
    _ = @import("options_test.zig");
    _ = @import("option_paths_test.zig");
    _ = @import("ask_test.zig");
    _ = @import("side_cues_test.zig");
    _ = @import("variations_test.zig");
    _ = @import("trials_test.zig");
    _ = @import("preview_test.zig");
    _ = @import("events_test.zig");
    _ = @import("actor_events_test.zig");
    _ = @import("barks_test.zig");
    _ = @import("resets_test.zig");
    _ = @import("visits_test.zig");
    _ = @import("saves_test.zig");
    _ = @import("loads_test.zig");
    _ = @import("reloads_test.zig");
    _ = @import("replacements_test.zig");
    _ = @import("reads_test.zig");
    _ = @import("errors_test.zig");
    _ = @import("languages_test.zig");
    _ = @import("watcher_language_test.zig");
    _ = @import("console_language_test.zig");
    _ = @import("tags_test.zig");
    _ = @import("watcher_test.zig");
    _ = console;
    _ = @import("console_record.zig");
    _ = @import("console_test.zig");
    _ = session;
    _ = console_replay;
    _ = @import("session_test.zig");
    _ = @import("console_game_test.zig");
    _ = @import("console_server.zig");
    _ = @import("console_server_test.zig");
    _ = krtest_read;
    _ = krtest_check;
    _ = krtest_run;
    _ = @import("krtest_expect.zig");
    _ = @import("krtest_read_test.zig");
    _ = @import("samples_test.zig");
    _ = @import("cue_table_test.zig");
    _ = @import("answer_calls_test.zig");
}
