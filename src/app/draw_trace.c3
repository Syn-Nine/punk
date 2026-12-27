module punk;

fn void end_draw_trace_command(DString* out, float alpha, LayerBlend mode) {
    if (alpha != 1.0f) out.appendf(",\"alpha\":%.9g", alpha);
    if (mode != NORMAL) out.appendf(",\"mode\":\"%s\"", LayerBlend::names[mode]);
    out.append_char('}');
}

fn void? write_draw_trace(DString* out, Game* game) {
    out.append_char('[');
    DrawQueue* queue = &game.graphics.queue;
    bool first = true;
    foreach (cmd : queue.commands[:queue.length]) {
        if (cmd.kind == END_PASS) continue;
        if (out.len() >= HEADLESS_SNAPSHOT_LIMIT) return HEADLESS_SNAPSHOT_SIZE~;
        if (!first) out.append_char(',');
        first = false;
        switch (cmd.kind) {
            case BEGIN_PASS:
                out.appendf("{\"op\":\"clear\",\"color\":%d,\"implicit\":true}", (int)cmd.data.pass.color);
            case CLEAR:
                out.appendf("{\"op\":\"clear\",\"color\":%d", (int)cmd.data.clear.color);
                end_draw_trace_command(out, cmd.data.clear.alpha, cmd.mode);
            case PIXEL:
                PixelCmd pixel = cmd.data.pixel;
                out.appendf("{\"op\":\"pixel\",\"pos\":[%.9g,%.9g],\"color\":%d", pixel.pos.x, pixel.pos.y, (int)pixel.color);
                end_draw_trace_command(out, pixel.alpha, cmd.mode);
            case LINE:
                LineCmd line = cmd.data.line;
                out.appendf("{\"op\":\"line\",\"from\":[%.9g,%.9g],\"to\":[%.9g,%.9g],\"color\":%d",
                    line.from.x, line.from.y, line.to.x, line.to.y, (int)line.color);
                end_draw_trace_command(out, line.alpha, cmd.mode);
            case RECT:
                RectCmd rect = cmd.data.rect;
                out.appendf("{\"op\":\"rect\",\"pos\":[%.9g,%.9g],\"size\":[%.9g,%.9g],\"color\":%d",
                    rect.bounds.x, rect.bounds.y, rect.bounds.w, rect.bounds.h, (int)rect.color);
                end_draw_trace_command(out, rect.alpha, cmd.mode);
            case CIRCLE:
                CircleCmd circle = cmd.data.circle;
                out.appendf("{\"op\":\"circle\",\"pos\":[%.9g,%.9g],\"radius\":%d,\"color\":%d",
                    circle.center.x, circle.center.y, circle.radius, (int)circle.color);
                end_draw_trace_command(out, circle.alpha, cmd.mode);
            case TEXT:
                TextCmd text = cmd.data.text;
                out.appendf("{\"op\":\"text\",\"pos\":[%.9g,%.9g],\"color\":%d,\"align\":\"%s\",\"label\":",
                    text.pos.x, text.pos.y, (int)text.color, TextAlign::names[text.align]);
                write_snapshot_string(out, (String)game.scratch.bytes[text.addr:text.length])!;
                end_draw_trace_command(out, text.alpha, cmd.mode);
            case SPRITE:
                SpriteCmd sprite = cmd.data.sprite;
                out.appendf("{\"op\":\"sprite\",\"atlas\":%d,\"src\":[%.9g,%.9g,%.9g,%.9g],\"pos\":[%.9g,%.9g],\"flip_x\":%s,\"color\":%d",
                    sprite.texture, sprite.src.x, sprite.src.y, sprite.src.w, sprite.src.h,
                    sprite.dst.x, sprite.dst.y, sprite.flip_x ? "true" : "false", (int)sprite.color);
                if (sprite.dst.w != sprite.src.w || sprite.dst.h != sprite.src.h) {
                    out.appendf(",\"size\":[%.9g,%.9g]", sprite.dst.w, sprite.dst.h);
                }
                end_draw_trace_command(out, sprite.alpha, cmd.mode);
            default: unreachable("unknown drawing command");
        }
    }
    out.append_char(']');
}
