module punk;
import std::collections;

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
fn void? Checker.bind_collection_arguments(&self, ExprListMethod* expr, bool object, int arity = -1) {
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


//---------------------------------------------------------
fn void Checker.bind_native_collection_method(&self, ExprListMethod* expr, TypeKind owner) {
    if (expr.native_symbol != SYMBOL_INVALID) return;
    String family;
    TypeId receiver_type;
    switch (owner) {
        case STRING:
            family = "str";
            receiver_type = TYPE_STRING;
        case OBJ:
        case VAR:
            if (owner == OBJ || expr.name.text == "keys" || expr.name.text == "values") {
                family = "obj";
                receiver_type = TYPE_OBJ;
                break;
            }
            nextcase LIST;
        case LIST:
            family = "list";
            receiver_type = TYPE_LIST_INPUT;
        default:
            return;
    }
    String qualified = string::tformat("%s::%s", family, expr.name.text);
    SymbolId id = self.symbols.lookup(qualified);
    if (id == SYMBOL_INVALID) return;
    Symbol symbol = self.symbols.symbols[id];
    if (symbol.kind != FUNCTION_NATIVE) return;
    Signature signature = self.signatures.sigs[symbol.sig_id];
    if (!signature.param_count) return;
    TypeId first_type = self.signatures.params[signature.param_start].type;
    // String method diagnostics already use the registered native signature.
    if (owner != STRING && first_type != receiver_type) return;
    expr.native_symbol = id;
    expr.args.push_front({ .value = expr.receiver, .reference_type = TYPE_INVALID });
}


//---------------------------------------------------------
fn void? Checker.check_list_order(&self, SourceSpan span, Type list) {
    if (list.kind != LIST) return;
    TypeKind element = self.kind_of(list.child_id);
    if (element == VAR || element == INT || element == FLOAT || element == STRING) return;
    return self.type_error(span, "list sort requires numeric or string elements.")~;
}

fn String Checker.closest_collection_method(&self, String name, String prefix, TypeId receiver, String[] intrinsic) => @pool() {
    List{String} names;
    names.push_all(intrinsic);
    foreach (symbol : self.symbols.symbols) {
        if (symbol.kind != FUNCTION_NATIVE || !symbol.name.starts_with(prefix)) continue;
        Signature signature = self.signatures.sigs[symbol.sig_id];
        if (!signature.param_count || self.signatures.params[signature.param_start].type != receiver) continue;
        names.push(symbol.name[prefix.len..]);
    }
    return closest_identifier(name, names.array_view());
}
