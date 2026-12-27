//! kreate's compiler: imports a story's files and links them (spec §13.2). So far the front
//! end's tokenizer (M1.2), line-text scanner (M1.3), and the syntax tree and parser of
//! expressions (M1.4.1), cues, options, asks and rows (M1.4.2), and declarations
//! (M1.4.3); and of the per-file units (M2), the unit, its byte image and its dump (M2.1),
//! and a unit built from a file, with its syntax errors (M2.2).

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
}
