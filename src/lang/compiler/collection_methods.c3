module punk;

//---------------------------------------------------------
fn StorageWriteKind collection_write_kind(String name) {
    switch (name) {
        case "push": return PUSH;
        case "push_front": return PUSH_FRONT;
        case "insert_at": return INSERT_AT;
        case "erase_at": return ERASE_AT;
        case "pop": return POP;
        case "sort": return SORT;
        case "reverse": return REVERSE;
        case "insert": return INSERT_MEMBER;
        default: return REPLACE;
    }
}



//---------------------------------------------------------
fn int collection_write_arity(StorageWriteKind kind) {
    switch (kind) {
        case INSERT_MEMBER:
        case INSERT_AT: return 2;
        case PUSH:
        case PUSH_FRONT:
        case ERASE_AT: return 1;
        default: return 0;
    }
}
