//! The cue table (story_cue_table.zig, spec §11.1.6): every sample's, as its golden.

const story_testing = @import("story_testing.zig");
const story_tree_test = @import("story_tree_test.zig");

test "every sample story's cue table is its golden dump" {
    try story_tree_test.expect_golden_dumps("cues", story_testing.cue_table_text);
}
