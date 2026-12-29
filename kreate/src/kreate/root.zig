//! kreate for a host: plays a linked story (spec §8, §11.3). A Zig core imports this module
//! as `kreate` and makes a `Story` from a linked story. So far a new story state, its
//! variables at their starting values (M4.1.1), the environment that evaluates code on it
//! (M4.1.2), a step's printed lines (M4.1.3), runs that play cues and their rows (M4.1.4),
//! menus and picks (M4.1.5), asks and waiting uses (M4.1.6), variations (M4.1.7), and
//! `happen` events, trial runs, barks and the event queue (M4.1.8), resets (M4.1.9), and
//! saves and their hash (M4.1.11), loads (M4.1.12), reloads (M5.1.9), data replacements
//! (M4.2.7), and reads by path (M4.2.11).

const compiler = @import("compiler");
const runtime = @import("runtime");

pub const Story = @import("story.zig").Story;
pub const Host = @import("host.zig").Host;
/// A variable's, an argument's or a data value, its text or set with its words in a heap.
pub const Value = runtime.values.Value;
pub const Heap = runtime.values.Heap;
pub const Linked = compiler.story_linked.Linked;
pub const File = link_module.File;
pub const Linking = link_module.Linking;
pub const link = link_module.link;
/// The alignment of the memory `link` and `Story.init` take.
pub const alignment_max = link_module.alignment_max;
pub const link_memory_bytes_before_link = link_module.memory_bytes_before_link;
const link_module = @import("link.zig");
/// Loads a linked story from an image `kreate build` wrote, in `load_memory_bytes` bytes of
/// memory. `load_trusted` checks less in a release build: for the image this build embeds.
pub const load = compiler.linked_image.load;
pub const load_trusted = compiler.linked_image.load_trusted;
pub const load_memory_bytes = compiler.linked_image.load_memory_bytes;
/// What the file `kreate bind --zig` writes is made of (§11.3.3).
pub const bindings = @import("bindings.zig");
/// A story's files as they are saved, for a dev build that links its story itself (§11.3.7).
pub const Watcher = @import("watcher.zig").Watcher;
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
pub const events = @import("events.zig");
pub const resets = @import("resets.zig");
pub const saves = @import("saves.zig");
pub const loads = @import("loads.zig");
pub const reloads = @import("reloads.zig");
pub const replacements = @import("replacements.zig");
pub const reads = @import("reads.zig");
/// Why `Story.set_data` refused a document.
pub const Diagnostic = @import("kreate_data").Diagnostic;
pub const sample_testing = @import("sample_testing.zig");

test {
    _ = state;
    _ = environment;
    _ = places;
    _ = streams;
    _ = output;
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
    _ = replacements;
    _ = bindings;
    _ = @import("bindings_test.zig");
    _ = link_module;
    _ = @import("link_test.zig");
    _ = @import("story.zig");
    _ = @import("story_test.zig");
    _ = @import("environment_test.zig");
    _ = @import("output_test.zig");
    _ = @import("run_test.zig");
    _ = @import("options_test.zig");
    _ = @import("ask_test.zig");
    _ = @import("side_cues_test.zig");
    _ = @import("variations_test.zig");
    _ = @import("trials_test.zig");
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
    _ = @import("tags_test.zig");
    _ = @import("watcher_test.zig");
    _ = @import("samples_test.zig");
}
