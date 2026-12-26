//! kreate's compiler: imports a story's files and links them (spec §13.2). So far the front
//! end's tokenizer (M1.2) and line-text scanner (M1.3).

const core = @import("core");
const kreate_data = @import("kreate_data");

pub const tokenizer = @import("tokenizer.zig");
pub const line_text = @import("line_text.zig");

comptime {
    _ = core.limits;
    _ = kreate_data;
}

test {
    _ = tokenizer;
    _ = @import("tokenizer_test.zig");
    _ = line_text;
    _ = @import("line_text_test.zig");
}
