//! Every limit of spec §13.1, as a named constant with its section. An exceeded limit is an
//! error, at compile or link time where it can be known.

/// Files per story (§3.1).
pub const files_per_story_max: u32 = 1024;
/// Folder depth (§3.1).
pub const folder_depth_max: u32 = 8;
/// File size, in bytes: a `.krt`, data or schema file (§2.1).
pub const file_bytes_max: u32 = 1024 * 1024;
/// Errors told of one file; those past it are only counted.
pub const errors_per_file_max: u32 = 256;
/// Areas per story (§4.6).
pub const areas_per_story_max: u32 = 1024;
/// Cues per area (§4.7).
pub const cues_per_area_max: u32 = 256;
/// Options per cue or `ask` (§4.8, §5.8).
pub const options_per_body_max: u32 = 16;
/// Side cues joined per cue (§4.7).
pub const side_cues_per_cue_max: u32 = 16;
/// Options offered per step (§8.5).
pub const options_offered_per_step_max: u32 = 32;
/// Cues played per step (§8.5).
pub const cues_played_per_step_max: u32 = 64;
/// `needs` and `wants` lines per cue or option (§4.7, §4.8).
pub const conditions_per_body_max: u32 = 16;
/// `also:` rows per branch (§5.6).
pub const also_rows_per_branch_max: u32 = 3;
/// Rows per cue, option or routine (§5).
pub const rows_per_body_max: u32 = 256;
/// Waiting asks: the nesting of `ask` (§5.8).
pub const waiting_asks_max: u32 = 8;
/// Waiting uses (§5.4).
pub const waiting_uses_max: u32 = 1;
/// Variables, all scopes (§4.1).
pub const variables_max: u32 = 4096;
/// Enums per story (§3.5).
pub const enums_max: u32 = 64;
/// Items per enum (§3.5); a set is a bitmap of 1 to 16 64-bit words, by its enum.
pub const items_per_enum_max: u32 = 1024;
/// Variation sites (§5.7).
pub const variation_sites_max: u32 = 16384;
/// Choices per variation site (§5.7).
pub const choices_per_site_max: u32 = 16;
/// Inline nesting, in braces (§2.3).
pub const inline_nesting_max: u32 = 3;
/// Routine depth (§4.5).
pub const routine_depth_max: u32 = 8;
/// Function depth (§4.4).
pub const function_depth_max: u32 = 32;
/// Evaluation steps per starting value (§4.2).
pub const evaluation_steps_per_starting_value_max: u32 = 65_536;
/// Characters per story (§4.9).
pub const characters_max: u32 = 256;
/// Tones per character (§5.2).
pub const tones_per_character_max: u32 = 16;
/// Actors, characters and props (§4.9, §4.10).
pub const actors_max: u32 = 256;
/// Handle length, in bytes (§4.9).
pub const handle_bytes_max: u32 = 64;
/// `on` lines per story (§8.7).
pub const on_lines_max: u32 = 2048;
/// Areas per `on` line (§8.7).
pub const areas_per_on_line_max: u32 = 16;
/// Queued events (§8.7).
pub const queued_events_max: u32 = 16;
/// Line token length, in bytes (§2.2).
pub const line_token_bytes_max: u32 = 1024;
/// Tags per line (§9.4).
pub const tags_per_line_max: u32 = 8;
/// Text value length, in bytes (§6.3).
pub const text_value_bytes_max: u32 = 1024;
/// Slots per text template (§3.6.11).
pub const text_template_slots_max: u32 = 32;
/// Picks per story (§8.2).
pub const picks_per_story_max: u32 = (1 << 31) - 1;
/// Data files per story (§3.6).
pub const data_files_per_story_max: u32 = 256;
/// Data file size, in bytes (§3.6).
pub const data_file_bytes_max: u32 = 1024 * 1024;
/// Nesting of data values (§3.6).
pub const data_nesting_max: u32 = 32;
/// Languages (§10.1).
pub const languages_max: u32 = 64;
/// Data overlays per language (§10.1.7).
pub const data_overlays_per_language_max: u32 = 256;
/// Translation units per story (§10.2): its lines, titles, names, and marked tags and data.
pub const translation_units_max: u32 = 262_144;
/// Entries of the lock file's lines, and of its declarations: the retired ones too (§10.2).
pub const lock_entries_max: u32 = 1_048_576;
/// New owners that hold one same text, past which it tells nothing of where a line moved
/// (§10.2.3).
pub const lock_owners_per_text_max: u32 = 1024;
/// The lock file's size, in bytes (§10.2).
pub const lock_file_bytes_max: u32 = 256 * 1024 * 1024;
/// A language's catalog's size, in bytes (§10.3).
pub const catalog_file_bytes_max: u32 = 256 * 1024 * 1024;
/// The cast's files in a story's bundle (§11.4.8): its document and its schema.
pub const bundle_tool_files_max: u32 = 2;
/// Entries of a bundle (§11.4.8): the linked story, a pack for each language but the source,
/// and the cast's files.
pub const bundle_entries_max: u32 = 1 + (languages_max - 1) + bundle_tool_files_max;
/// An entry of a bundle, in bytes, once it is unpacked (§11.4.8).
pub const bundle_entry_bytes_max: u32 = 64 * 1024 * 1024;
/// A bundle's size, in bytes (§11.4.8).
pub const bundle_bytes_max: u32 = 256 * 1024 * 1024;
/// Cast members (§3.7.2).
pub const cast_members_max: u32 = 256;
/// Tones per cast member (§3.7.2).
pub const tones_per_cast_member_max: u32 = 16;
/// Tag keys (§3.7.3).
pub const tag_keys_max: u32 = 256;
/// Entries per data map or array (§3.6).
pub const data_entries_per_container_max: u32 = 4096;
/// Random streams: one per area (§8.13).
pub const random_streams_max: u32 = areas_per_story_max;
/// Folders per `@reset` (§8.12).
pub const folders_per_reset_max: u32 = 16;
/// Settings per event (§8.7.7).
pub const settings_per_event_max: u32 = 16;
/// Calls of extern routines a preview of an option lists (§11.1.12).
pub const calls_per_preview_max: u32 = 32;
/// Extern functions (§4.4).
pub const extern_functions_max: u32 = 1024;
/// Commands in a session that can be played again (§11.4.5).
pub const session_commands_max: u32 = 4096;
/// Parser nesting: the depth of the parsers' explicit stacks (§14).
pub const parser_nesting_max: u32 = 32;

comptime {
    // A set's bitmap holds every item of its enum in at most 16 64-bit words.
    if (items_per_enum_max > 16 * 64) @compileError("items_per_enum_max exceeds a set's bitmap");
    if (data_file_bytes_max > file_bytes_max) @compileError("a data file is a file");
    if (bundle_entry_bytes_max > bundle_bytes_max) @compileError("an entry is in its bundle");
    if (data_nesting_max > parser_nesting_max) @compileError("data nesting exceeds the parser's");
}
