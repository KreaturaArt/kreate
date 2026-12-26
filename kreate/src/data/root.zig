//! `kreate_data`: kreate's own Ziggy reader (spec §3.6, §11.3.4). It decodes one document into
//! a Zig type the caller declares and checks it against its schema, with no story.

const core = @import("core");

pub const tokenizer = @import("tokenizer.zig");
pub const document = @import("document.zig");
pub const schema = @import("schema.zig");
pub const check = @import("check.zig").check;
pub const Diagnostic = @import("diagnostic.zig").Diagnostic;

comptime {
    _ = core.limits;
}

test {
    _ = tokenizer;
    _ = document;
    _ = schema;
    _ = @import("check.zig");
    _ = @import("values.zig");
    _ = @import("schema_tokenizer.zig");
    _ = @import("schema_markers.zig");
    _ = @import("diagnostic.zig");
    _ = @import("samples_test.zig");
}
