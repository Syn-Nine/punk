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


//---------------------------------------------------------
fn bool ExprListMethod.qualified(ExprListMethod self) {
    return self.namespace_kind == VAR_LIST || self.namespace_kind == VAR_OBJ;
}


//---------------------------------------------------------
fn String collection_receiver_name(bool object) {
    return object ? "object" : "xs";
}


//---------------------------------------------------------
fn void? Checker.bind_collection_arguments(Checker* self, ExprListMethod* expr, bool object, int arity = -1) {
    bool qualified = expr.qualified();
    StorageWriteKind operation = collection_write_kind(expr.name.text);
    if (arity < 0) arity = collection_write_arity(operation);
    CallParameter[3] parameters = {
        { .name = collection_receiver_name(object) },
        { .name = "value" },
        { .name = "value" },
    };
    if (operation == INSERT_MEMBER || (object && expr.name.text == "contains")) parameters[1].name = "key";
    if (operation == INSERT_AT || operation == ERASE_AT) parameters[1].name = "index";
    int offset = qualified ? 0 : 1;
    self.bind_arguments(expr.name.span, expr.name,
        parameters[offset:arity + (int)qualified], expr.args.array_view())!;
    foreach (arg : expr.args) {
        if (qualified && arg.parameter == 0) continue;
        expr.operands[arg.parameter - (int)qualified] = arg.value;
    }
}
