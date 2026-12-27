module punk;
import std::io::path;

const int MAX_IMPORT_DEPTH = 64;

struct ModuleParse {
    StmtIdList globals;
    bool[HandlerKind::len] handlers;
    bool game_declared;
    int depth;
    int[MAX_IMPORT_DEPTH + 1] active;
    String root_path;
    sz source_bytes;
}

fn void? Parser.import_source(Parser* p) {
    p.advance()!;
    Token path = p.consume(STRING, "expected a quoted .punk path after import.")!;
    p.consume_eol()!;

    String name = path.text;
    if (!name.ends_with(".punk") || name.contains_char(0) || name[0] == '/' ||
        name[0] == '\\' || (name.len > 1 && name[1] == ':')) {
        return p.syntax_error(path.span, "import requires a relative .punk path.")~;
    }

    Diagnostics* diagnostics = p.diagnostics;
    ModuleParse* state = p.module_parse;
    if (!state.root_path.len) {
        if (try absolute = diagnostics.file_path.to_absolute_path(tmem)) state.root_path = (String)absolute;
    }
    String joined = asset_path(diagnostics.source_path(p.lexer.file), name);
    Path? normalized = joined.to_absolute_path(tmem);
    if (catch err = normalized) return p.syntax_error(path.span, "could not resolve import path.")~;
    String source_path = (String)normalized;

    int file_id = -1;
    if (source_path == state.root_path) {
        file_id = 0;
    } else {
        foreach (index, source : diagnostics.imports) {
            if (source.path != source_path) continue;
            file_id = (int)index + 1;
            break;
        }
    }
    if (file_id >= 0) {
        foreach (active : state.active[:state.depth]) {
            if (active == file_id) return p.import_cycle(path.span, file_id)~;
        }
        return;
    }

    if (state.depth >= state.active.len) {
        return p.syntax_error(path.span, "import nesting limit exceeded.")~;
    }
    if (!path::is_file(normalized)) {
        diagnostics.report_platform_failed_to_read_file(source_path, path.span);
        return IO_ERROR~;
    }
    ByteBuffer buffer;
    diagnostics.read_game_source(source_path, &buffer, path.span)!;
    defer (catch err) byte_buffer_release(&buffer);
    state.source_bytes += buffer.bytes.len;
    if (state.source_bytes > MAX_SCRIPT_BYTES) {
        return p.syntax_error(path.span, "combined cart source exceeds the script size limit.")~;
    }

    if (!diagnostics.imports.is_initialized()) diagnostics.imports.init(mem, 0);
    diagnostics.imports.push({ .path = source_path.copy(mem), .buffer = buffer });
    ByteBuffer imported = buffer;
    buffer = {}; // Keep imported source text alive for diagnostics and bytecode.
    file_id = (int)diagnostics.imports.len();

    Parser child = { .image = p.image, .module_parse = state };
    child.init(p.ast, diagnostics, imported, file_id)!;
    child.parse_module_file()!;
}

fn fault Parser.import_cycle(Parser* p, SourceSpan span, int target) => @pool() {
    DString chain = dstring::temp_with_capacity(128);
    foreach (file_id : p.module_parse.active[:p.module_parse.depth]) {
        chain.append(p.diagnostics.source_path(file_id));
        chain.append(" -> ");
    }
    chain.append(p.diagnostics.source_path(target));
    return p.syntax_error(span, p.diagnostics.format_message("circular import: %s.", chain.str_view()));
}
