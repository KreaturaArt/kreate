//! What a diagnostic offers beside its message (spec §13.2.10): the edit that would mend it. A
//! name that names nothing was often meant to be one that could stand there, so those are
//! offered to `core.nearest`, and the one it finds is what the edit writes.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const story_diagnostics = @import("story_diagnostics.zig");
const story_tree = @import("story_tree.zig");
const tokenizer_module = @import("tokenizer.zig");
const unit_strings = @import("unit_strings.zig");

const DeclarationKind = @import("unit.zig").DeclarationKind;
const Edit = story_diagnostics.Edit;
const Nearest = core.nearest.Nearest;
const Tree = story_tree.Tree;
const none = story_tree.none;

/// The bytes `start` to `end` of a file.
pub const Span = struct { start: u32, end: u32 };

/// Offers every name of a scope, or those of one kind of declaration.
pub fn offer_scope(
    nearest: *Nearest,
    tree: *const Tree,
    namespace: story_tree.Namespace,
    kind: ?DeclarationKind,
) void {
    for (tree.slots) |slot| {
        if (slot.namespace != @backingInt(namespace)) continue;
        if (kind) |only| {
            if (slot.target.kind != .declaration) continue;
            if (tree.declarations[slot.target.index].kind != only) continue;
        }
        nearest.offer(tree.strings.get(slot.name));
    }
}

/// Offers every name seen from `scope`, a declaration or `none`, in `folder` (spec §3.4.1).
pub fn offer_visible(nearest: *Nearest, tree: *const Tree, folder: u32, scope: u32) void {
    var declaration = scope;
    // A scope comes before what stands in it, and a folder before its folders.
    for (0..tree.declarations.len) |_| {
        if (declaration == none) break;
        offer_scope(nearest, tree, tree.declaration_namespace(declaration), null);
        declaration = tree.declarations[declaration].scope;
    }
    var outer = folder;
    for (0..tree.folders.len) |_| {
        if (outer == none) break;
        offer_scope(nearest, tree, tree.folder_namespace(outer), null);
        outer = tree.folders[outer].parent;
    }
    assert(declaration == none and outer == none);
}

/// Offers the items of the enum `owner`, found in the slots of a tree that may still be built.
pub fn offer_items(
    nearest: *Nearest,
    strings: unit_strings.Strings,
    slots: []const story_tree.Slot,
    declarations: []const story_tree.Declaration,
    owner: u32,
) void {
    assert(declarations[owner].kind == .@"enum");
    for (slots) |slot| {
        if (slot.namespace != @backingInt(story_tree.Namespace.items)) continue;
        assert(slot.target.kind == .declaration);
        const declaration = declarations[slot.target.index];
        if (declaration.kind != .item or declaration.scope != owner) continue;
        nearest.offer(strings.get(slot.name));
    }
}

/// The edit that writes the name `nearest` found at `span` of the file at `path`. A name that
/// only stands in quotes isn't suggested.
pub fn edit_at(nearest: *const Nearest, path: []const u8, span: Span) ?Edit {
    assert(span.start < span.end);
    const name = nearest.found() orelse return null;
    if (!is_plain(name)) return null;
    return .{ .path = path, .start = span.start, .end = span.end, .text = name };
}

fn is_plain(name: []const u8) bool {
    if (tokenizer_module.keyword_tag(name) != null) return false;
    var tokenizer: tokenizer_module.Tokenizer = .init(name);
    const token = tokenizer.next();
    return token.tag == .identifier and token.end == name.len and name[0] != '@';
}

/// Where the name at `step` of the path at byte `start` of a script stands, without its dot.
pub fn step_span(source: []const u8, start: u32, step: u32) Span {
    var tokenizer: tokenizer_module.Tokenizer = .init_at(source, start);
    var token = tokenizer.next();
    for (0..step) |_| token = tokenizer.next();
    const has_dot = source[token.start] == '.';
    assert(token.tag == if (has_dot) tokenizer_module.Tag.dot_name else .identifier);
    return .{ .start = token.start + @intFromBool(has_dot), .end = token.end };
}

/// Where the tone stands of a spoken line whose speaker, a path of `names_count` names, starts
/// at byte `start` of a script.
pub fn tone_span(source: []const u8, start: u32, names_count: u32) Span {
    assert(names_count >= 1);
    var tokenizer: tokenizer_module.Tokenizer = .init_at(source, start);
    for (0..names_count) |_| _ = tokenizer.next();
    const colon = tokenizer.next();
    const parenthesis = tokenizer.next();
    assert(colon.tag == .colon and parenthesis.tag == .paren_left);
    const tone = tokenizer.next();
    return .{ .start = tone.start, .end = tone.end };
}

/// Where `text` stands in the Ziggy file `source`, inside the quotes of the string or after the
/// dot of the item at byte `start`. None for a string whose escapes are more than its text.
pub fn text_span(source: []const u8, start: u32, text: []const u8) ?Span {
    assert(start < source.len);
    const first = start + 1;
    if (!std.mem.startsWith(u8, source[first..], text)) return null;
    return .{ .start = first, .end = first + @as(u32, @intCast(text.len)) };
}
