//-----------------------------------------------------------------------------
// tests for compiler symbol storage
//-----------------------------------------------------------------------------
module punk::testing::compiler;
import std::io;


//-----------------------------------------------------------------------------
fn bool test_check(bool condition, String report) {
    if (!condition) io::printfn("FAIL: %s", report);
    return condition;
}


//-----------------------------------------------------------------------------
fn SourceSpan mock_span(int width) {
    static int line = 0;
    static int start = 0;

    SourceSpan ret = {
        .file_id = 1,
        .line = line,
        .start = start,
        .end = start + width, // half open
    };

    line += 1;
    start += width + 1;
    return ret;
}


//-----------------------------------------------------------------------------
fn int run_symbol_tests() {
    int failures = 0;
    SymbolTable table;
    table.init();


    // attempt to get invalid symbol
    if (catch err = table.get_symbol_by_ref(-1)) {
        // success
    } else {
        test_check(false, "attempted to get symbol ref with invalid id -1");
        failures++;
    }

    if (catch err = table.get_symbol_by_ref(1)) {
        // success
    } else {
        test_check(false, "attempted to get symbol ref with invalid id 1");
        failures++;
    }

    // try to leave global scope
    if (catch err = table.leave_scope()) {
        // caught attempt to leave scope
    } else {
        test_check(false, "attempted to leave global scope");
        failures++;
    }



    // add global constant
    SourceSpan const_span = mock_span(7);
    SymbolDeclareResult global_const = table.declare(
        "myconst", CONSTANT, const_span
    );

    if (!test_check(
        global_const.success &&
        global_const.status == DECLARED &&
        global_const.id == 0,
        "failed to declare global const")) failures++;
    
    SymbolId const_sym_id = table.lookup("myconst");
    if(!test_check(
        const_sym_id != punk::SYMBOL_INVALID,
        "table lookup returned not found for global const")) failures++;

    if(!test_check(
        const_sym_id == global_const.id,
        "table lookup returned wrong id for global const")) failures++;

    Symbol*? const_sym = table.get_symbol_by_ref(global_const.id);
    if (catch err = const_sym) {
        test_check(false, "failed to get global const ref by id");
        failures++;
    }
    else {
        if (!test_check(const_sym.kind == SymbolKind.CONSTANT,
            "global constant is not const")) failures++;
    }

    // attempt to shadow the global const
    SourceSpan const_span_2 = mock_span(7);
    SymbolDeclareResult global_const_2 = table.declare(
        "myconst", CONSTANT, const_span_2
    );

    if (!test_check(
        !global_const_2.success &&
        global_const_2.status == SHADOWS_CONSTANT &&
        global_const_2.id == const_sym_id,
        "failed to reject global const redefinition")) failures++;
    
    SymbolId const_sym_id_2 = table.lookup("myconst");

    
    // add non-constant global
    SourceSpan global_span = mock_span(8);
    SymbolDeclareResult global_var = table.declare(
        "myglobal", GLOBAL_VAR, global_span
    );

    if (!test_check(
        global_var.success &&
        global_var.status == DECLARED &&
        global_var.id != punk::SYMBOL_INVALID &&
        global_var.id != const_sym_id,
        "failed to declare global var")) failures++;

    
    // check for catching missing var
    int symbol_count = (int)table.symbols.len();
    if (!test_check(
        table.lookup("missing") == punk::SYMBOL_INVALID &&
        (int)table.symbols.len() == symbol_count,
        "failed to error on missing name")) failures++;


    // redeclare global var
    SourceSpan global_span_2 = mock_span(8);
    SymbolDeclareResult global_var_2 = table.declare(
        "myglobal", GLOBAL_VAR, global_span_2
    );

    if (!test_check(
        global_var_2.success &&
        global_var_2.status == REDECLARED &&
        global_var_2.id != punk::SYMBOL_INVALID &&
        global_var_2.id != global_var.id,
        "failed to redeclare global var")) failures++;

    
    // go down into a local scope
    ScopeId global_scope = table.current_scope();
    ScopeId local_scope = table.enter_scope();
    if (!test_check(local_scope != global_scope,
        "failed to enter new scope")) failures++;

    
    // local that shadows global
    SourceSpan local_span = mock_span(7);
    SymbolDeclareResult local_var = table.declare(
        "mylocal", LOCAL_VAR, local_span
    );

    if (!test_check(
        local_var.success &&
        local_var.status == DECLARED &&
        local_var.id != punk::SYMBOL_INVALID &&
        local_var.id != global_var_2.id,
        "failed to declare local var")) failures++;

    // get local
    SymbolId local_sym_id = table.lookup("mylocal");
    if(!test_check(
        local_sym_id != punk::SYMBOL_INVALID,
        "table lookup returned not found for local var")) failures++;

    if(!test_check(
        local_sym_id == local_var.id,
        "table lookup returned wrong id for local var")) failures++;

    Symbol*? local_sym = table.get_symbol_by_ref(local_sym_id);
    if (catch err = local_sym) {
        test_check(false, "failed to get local var ref by id");
        failures++;
    }
    else {
        if (!test_check(local_sym.kind == SymbolKind.LOCAL_VAR,
            "local var has wrong kind")) failures++;
    }


    // local only var
    SourceSpan local_span_2 = mock_span(9);
    SymbolDeclareResult local_only_var = table.declare(
        "localonly", LOCAL_VAR, local_span_2
    );

    if (!test_check(
        local_only_var.success &&
        local_only_var.status == DECLARED &&
        local_only_var.id != punk::SYMBOL_INVALID &&
        local_only_var.id != local_var.id,
        "failed to declare local only var")) failures++;

    
    // go down a scope
    ScopeId local_scope_2 = table.enter_scope();
    if (!test_check(local_scope_2 != local_scope,
        "failed to enter new local scope")) failures++;


    // get the higher level local
    SymbolId local_sym_id_2 = table.lookup("localonly");
    if(!test_check(
        local_sym_id_2 != punk::SYMBOL_INVALID,
        "table lookup returned not found for local only var")) failures++;

    if(!test_check(
        local_sym_id_2 == local_only_var.id,
        "table lookup returned wrong id for local only var")) failures++;

    Symbol*? local_sym_2 = table.get_symbol_by_ref(local_sym_id_2);
    if (catch err = local_sym_2) {
        test_check(false, "failed to get local only var ref by id");
        failures++;
    }
    else {
        if (!test_check(local_sym_2.kind == SymbolKind.LOCAL_VAR,
            "local only var has wrong kind")) failures++;
    }

    
    // go up one scope
    if (catch err = table.leave_scope()) {
        test_check(false, "failed to leave local scope 2");
        failures++;
    }
    if (!test_check(
        table.current_scope() != local_scope_2 &&
        table.current_scope() == local_scope,
        "popped to wrong scope")) failures++;


    // make sure we can still see the local only var
    SymbolId local_sym_id_3 = table.lookup("localonly");
    if(!test_check(
        local_sym_id_3 != punk::SYMBOL_INVALID &&
        local_sym_id_3 == local_sym_id_2,
        "table lookup returned not found for local only var after popping local scope 2")) failures++;

    
    // go back up to global scope
    if (catch err = table.leave_scope()) {
        test_check(false, "failed to leave local scope 1");
        failures++;
    }
    if (!test_check(
        table.current_scope() == global_scope,
        "failed to pop to global scope")) failures++;


    // make sure we cannot still see the local only var
    SymbolId local_sym_id_4 = table.lookup("localonly");
    if(!test_check(
        local_sym_id_4 == punk::SYMBOL_INVALID,
        "table lookup failed to return symbol not found for local only var while in global scope")) failures++;

    // make sure we can still see the redeclared global var
    SymbolId global_sym_2 = table.lookup("myglobal");
    if(!test_check(
        global_sym_2 != punk::SYMBOL_INVALID &&
        global_sym_2 == global_var_2.id,
        "table lookup failed to return symbol for redeclared global var after returning to global scope")) failures++;


    // grow table
    for (int i = 0; i < 256; i++) {
        String name = string::format(mem, "growth_%d", i);
        SymbolDeclareResult added = table.declare(name, GLOBAL_VAR, global_span);
        if (!test_check(added.status == DECLARED,
            "failed to grow table")) {
            failures++;
            break;
        }
    }
    Symbol*? global_sym = table.get_symbol_by_ref(global_sym_2);
    if (catch err = global_sym) {
        test_check(false, "failed to get global var after table growth");
        failures++;
    }
    else {
        if (!test_check(
            table.lookup("myglobal") == global_sym_2 &&
            global_sym.name == "myglobal",
            "global var damaged after table growth")) failures++;
    }
    

    // reset table test
    table.reset();
    if (!test_check(table.current_scope() == 0 &&
        table.lookup("myglobal") == punk::SYMBOL_INVALID,
        "reset table failed")) failures++;

    table.destroy();

    if (failures > 0) {
        io::printfn("Symbol tests failed: %d", failures);
        return 1;
    }
    io::printn("Symbol tests passed.");
    return 0;
}