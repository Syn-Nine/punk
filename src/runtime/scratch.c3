//---------------------------------------------------------
// scratch memory for game tempory data
//---------------------------------------------------------
module punk;

//---------------------------------------------------------
// STRUCTURES
//---------------------------------------------------------

struct Scratch {
    char[] bytes;
    int cursor;
}


//---------------------------------------------------------
fn int? Scratch.clone_text(Scratch* self, String text) {
    int length = text.len;
    if (length > self.bytes.len - self.cursor) return RSC_ERROR~;
    int addr = self.cursor;
    for (int i = 0; i < length; i++) {
        self.bytes[addr + i] = text[i];
    }
    self.cursor += length;
    return addr;
}


