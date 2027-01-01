//! `kreate_data`: kreate's own Ziggy reader (spec §3.6, §11.3.4). It decodes one document into
//! a Zig type the caller declares and checks it against its schema, with no story.

const core = @import("core");

pub const tokenizer = @import("tokenizer.zig");
pub const document = @import("document.zig");
pub const schema = @import("schema.zig");
pub const schema_markers = @import("schema_markers.zig");
pub const schema_tokenizer = @import("schema_tokenizer.zig");
pub const text_template_slots = @import("text_template_slots.zig");
pub const values = @import("values.zig");
pub const agree = @import("agree.zig").agree;
pub const check = @import("check.zig").check;
pub const check_finding = @import("check.zig").check_finding;
pub const StoryName = @import("check.zig").StoryName;
pub const Found = @import("check.zig").Found;

const decode_module = @import("decode.zig");
pub const decode = decode_module.decode;
pub const decode_checked = decode_module.decode_checked;
pub const output_bytes_max = decode_module.output_bytes_max;
pub const output_bytes_max_of_source = decode_module.output_bytes_max_of_source;
pub const Checked = decode_module.Checked;
pub const Input = decode_module.Input;
pub const Scratch = decode_module.Scratch;
pub const Error = decode_module.Error;
pub const Entry = @import("type_table.zig").Entry;
pub const KeyedEntry = @import("type_table.zig").KeyedEntry;
const items_module = @import("items.zig");
pub const Items = items_module.Items;
pub const keys_of = items_module.keys_of;
pub const Diagnostic = @import("diagnostic.zig").Diagnostic;

comptime {
    _ = core.limits;
}

test {
    _ = tokenizer;
    _ = document;
    _ = schema;
    _ = text_template_slots;
    _ = values;
    _ = @import("file_bytes.zig");
    _ = @import("check.zig");
    _ = @import("type_table.zig");
    _ = @import("decode_test.zig");
    _ = @import("fuzz_test.zig");
    _ = @import("schema_tokenizer.zig");
    _ = schema_markers;
    _ = @import("schema_defaults.zig");
    _ = @import("diagnostic.zig");
    _ = @import("samples_test.zig");
}
