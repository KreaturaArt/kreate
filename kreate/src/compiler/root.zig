//! kreate's compiler: imports a story's files and links them (spec §13.2). So far the front
//! end's tokenizer (M1.2), line-text scanner (M1.3), and the syntax tree and parser of
//! expressions (M1.4.1), cues, options, asks and rows (M1.4.2), and declarations
//! (M1.4.3); of the per-file units (M2), the unit, its byte image and its dump (M2.1),
//! and a unit built from a file, with its diagnostics (M2.2 to M2.9); and of the linker
//! (M3.1), a story's files and their units (M3.1.1), its declaration tree (M3.1.2), its
//! data files' names and enums (M3.1.3), its names resolved (M3.1.4), the forms and places of
//! its references (M3.1.5), and its paths into data and for the host (M3.1.6).

const core = @import("core");
const kreate_data = @import("kreate_data");

pub const tokenizer = @import("tokenizer.zig");
pub const line_text = @import("line_text.zig");
pub const ast = @import("ast.zig");
pub const parser = @import("parser.zig");
pub const diagnostics = @import("diagnostics.zig");
pub const unit = @import("unit.zig");
pub const unit_image = @import("unit_image.zig");
pub const unit_dump = @import("unit_dump.zig");
pub const unit_build = @import("unit_build.zig");
pub const story_files = @import("story_files.zig");
pub const story_import = @import("story_import.zig");
pub const story_walk = @import("story_walk.zig");
pub const story_tree = @import("story_tree.zig");
pub const story_resolve = @import("story_resolve.zig");
pub const story_forms = @import("story_forms.zig");
pub const story_answers = @import("story_answers.zig");
pub const story_routines = @import("story_routines.zig");
pub const story_data = @import("story_data.zig");
pub const story_documents = @import("story_documents.zig");
pub const story_paths = @import("story_paths.zig");
pub const story_node_paths = @import("story_node_paths.zig");
pub const story_replacement = @import("story_replacement.zig");
pub const story_references = @import("story_references.zig");
pub const story_reach = @import("story_reach.zig");
pub const story_types = @import("story_types.zig");
pub const story_keys = @import("story_keys.zig");
pub const story_event_data = @import("story_event_data.zig");
pub const story_tags = @import("story_tags.zig");
pub const story_tools = @import("story_tools.zig");
pub const story_cue_table = @import("story_cue_table.zig");
pub const story_notes = @import("story_notes.zig");
pub const story_linked = @import("story_linked.zig");
pub const story_link = @import("story_link.zig");
pub const linked_image = @import("linked_image.zig");
pub const linked_image_checks = @import("linked_image_checks.zig");
pub const story_starting = @import("story_starting.zig");
pub const story_dump = @import("story_dump.zig");
pub const story_state_keys = @import("story_state_keys.zig");
pub const memory_carver = @import("memory_carver.zig");
/// The sample stories, for the tests of the modules that build on this one.
pub const sample_testing = @import("sample_testing.zig");

comptime {
    _ = core.limits;
    _ = kreate_data;
}

test {
    _ = tokenizer;
    _ = @import("tokenizer_test.zig");
    _ = line_text;
    _ = @import("line_text_test.zig");
    _ = ast;
    _ = parser;
    _ = @import("parser_test.zig");
    _ = @import("parser_rows_test.zig");
    _ = @import("parser_declarations_test.zig");
    _ = @import("parser_resilience_test.zig");
    _ = @import("parser_buffers_test.zig");
    _ = diagnostics;
    _ = @import("diagnostics_test.zig");
    _ = @import("sample_testing.zig");
    _ = @import("unit_strings.zig");
    _ = @import("unit.zig");
    _ = @import("unit_image.zig");
    _ = @import("unit_image_test.zig");
    _ = @import("unit_dump.zig");
    _ = @import("unit_dump_test.zig");
    _ = @import("unit_declare.zig");
    _ = @import("unit_names.zig");
    _ = @import("unit_names_test.zig");
    _ = @import("unit_references.zig");
    _ = @import("unit_builtins.zig");
    _ = @import("unit_builtins_test.zig");
    _ = @import("unit_instructions.zig");
    _ = @import("unit_code_test.zig");
    _ = @import("unit_messages_test.zig");
    _ = @import("unit_rows_test.zig");
    _ = @import("unit_buffers_test.zig");
    _ = @import("unit_placement.zig");
    _ = @import("unit_placement_test.zig");
    _ = @import("unit_limits_test.zig");
    _ = @import("unit_build.zig");
    _ = @import("unit_build_test.zig");
    _ = @import("memory_carver.zig");
    _ = story_node_paths;
    _ = story_replacement;
    _ = @import("story_diagnostics.zig");
    _ = @import("story_files.zig");
    _ = @import("story_import.zig");
    _ = @import("story_walk.zig");
    _ = @import("story_import_test.zig");
    _ = @import("story_tree.zig");
    _ = @import("story_dump.zig");
    _ = @import("story_tree_test.zig");
    _ = @import("story_data.zig");
    _ = @import("story_data_test.zig");
    _ = @import("story_resolve.zig");
    _ = @import("story_resolve_test.zig");
    _ = @import("story_state_keys.zig");
    _ = @import("story_state_keys_test.zig");
    _ = @import("story_forms.zig");
    _ = @import("story_routines.zig");
    _ = @import("story_testing.zig");
    _ = @import("story_forms_test.zig");
    _ = @import("story_answers_test.zig");
    _ = @import("story_documents.zig");
    _ = @import("story_paths.zig");
    _ = @import("story_paths_test.zig");
    _ = @import("story_references.zig");
    _ = @import("story_references_test.zig");
    _ = @import("story_reach.zig");
    _ = @import("story_reach_test.zig");
    _ = @import("story_types.zig");
    _ = @import("story_types_test.zig");
    _ = @import("story_keys.zig");
    _ = @import("story_keys_test.zig");
    _ = @import("story_event_data_test.zig");
    _ = @import("story_tools_test.zig");
    _ = @import("story_templates.zig");
    _ = @import("story_cue_table_test.zig");
    _ = @import("story_notes_test.zig");
    _ = @import("story_limits_test.zig");
    _ = @import("story_linked.zig");
    _ = @import("story_link.zig");
    _ = @import("story_dump_linked.zig");
    _ = @import("story_linked_test.zig");
    _ = @import("linked_image.zig");
    _ = @import("linked_image_checks.zig");
    _ = @import("linked_image_test.zig");
    _ = @import("linked_image_load_test.zig");
    _ = @import("story_starting.zig");
    _ = @import("story_starting_test.zig");
}
