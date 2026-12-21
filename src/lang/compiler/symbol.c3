//---------------------------------------------------------
// compiler symbols and lexical scopes
//---------------------------------------------------------
module punk;
import std::io;
import std::collections;

alias SymbolId = int;
alias ScopeId = int;
alias StorageId = int;
alias ConstId = int;

const SymbolId SYMBOL_INVALID = -1;
const ScopeId SCOPE_NONE = -1;
const StorageId STORAGE_INVALID = -1;
const ConstId CONST_INVALID = -1;

//---------------------------------------------------------
// ENUMERATIONS
//---------------------------------------------------------

enum SymbolKind {
    CONSTANT,
    FUNCTION,
    FUNCTION_NATIVE,
    FUNCTION_PARAM,
    GLOBAL_VAR,
    HANDLER,
    LOCAL_VAR,
    STATIC_VAR,
}

enum SymbolDeclareStatus {
    DECLARED,
    REDECLARED,
    SHADOWS_CONSTANT,
    SHADOWS_FUNCTION,
    INVALID_SYMBOL_ID,
}


enum StorageKind {
    GLOBAL_SLOT,
    FRAME_SLOT,
}


//---------------------------------------------------------
// STRUCTURES
//---------------------------------------------------------


// interpret the location according to Symbol.kind.
union SymbolLocation {
    StorageId storage_id;
    ConstId const_id;
    StmtId function_stmt;
}

struct Symbol {
    bool reference;
    bool aliased_shape;
    int object_shape;
    int return_shape;
    String name;
    SymbolKind kind;
    SourceSpan declare_span;
    ScopeId scope;
    TypeId type_id;
    FuncId func_id;
    SignatureId sig_id;
    SymbolLocation location;
}

struct SymbolDeclareResult {
    bool success;
    SymbolDeclareStatus status;
    SymbolId id;
}

struct SymbolScope {
    ScopeId parent;
    HashMap{String, SymbolId} declarations;
}

struct StorageLocation {
    StorageKind kind;
    StmtId frame_root;
    int slot;
}

struct Storage {
    List{StorageLocation} locations;
    HashMap{StmtId, int} alloca_count;
}

struct SymbolTable {
    List{Symbol} symbols;
    List{SymbolScope} scopes;
    Storage storage;
    ScopeId current;
}


//---------------------------------------------------------
// FUNCTIONS
//---------------------------------------------------------

//---------------------------------------------------------
fn void SymbolTable.init(&self) {
    *self = {};
    self.scopes.push({ .parent = SCOPE_NONE });
    self.current = 0;
}


//---------------------------------------------------------
fn void SymbolTable.destroy(&self) {
    for (int i = 0; i < self.scopes.len(); i++) {
        self.scopes[i].declarations.free();
    }
    self.symbols.free();
    self.scopes.free();
    self.storage.locations.free();
    self.storage.alloca_count.free();
    *self = {};
}


//---------------------------------------------------------
fn void SymbolTable.reset(&self) {
    self.destroy();
    self.init();
}


//---------------------------------------------------------
fn ScopeId SymbolTable.current_scope(&self) {
    return self.current;
}


// //---------------------------------------------------------
// fn ScopeId SymbolTable.parent_scope(SymbolTable* self, ScopeId scope) {
//     if (scope < 0 || scope >= self.scopes.len()) return SCOPE_NONE;
//     return self.scopes[scope].parent;
// }


//---------------------------------------------------------
fn ScopeId SymbolTable.enter_scope(&self) {
    ScopeId parent = self.current;
    ScopeId child = (ScopeId)self.scopes.len();
    self.scopes.push({ .parent = parent });
    self.current = child;
    return child;
}


//---------------------------------------------------------
fn void? SymbolTable.leave_scope(&self) {
    if (self.current == SCOPE_NONE) return SYMBOL_ERROR~;
    ScopeId parent = self.scopes[self.current].parent;
    if (parent == SCOPE_NONE) return SYMBOL_ERROR~;
    self.current = parent;
}


//---------------------------------------------------------
fn SymbolDeclareResult SymbolTable.declare(
    SymbolTable* self,
    String name,
    SymbolKind kind,
    SourceSpan declare_span,
    StorageId storage_id = STORAGE_INVALID,
    FuncId function_id = FUNC_INVALID,
    SignatureId sig_id = SIGNATURE_INVALID,
    )
{
    SymbolId prev = self.lookup(name);
    bool new_local_binding = false;
    if (prev != SYMBOL_INVALID) {
        Symbol*? previous = self.get_symbol_by_ref(prev);
        if (catch err = previous) return { .status = INVALID_SYMBOL_ID, .id = prev };
        if (previous.kind == CONSTANT) return { .status = SHADOWS_CONSTANT, .id = prev };
        if (previous.kind == FUNCTION) return { .status = SHADOWS_FUNCTION, .id = prev };
        new_local_binding = previous.kind == FUNCTION_NATIVE && previous.scope != self.current;
    }

    SymbolScope* scope = &self.scopes[self.current];
    
    SymbolId id = (SymbolId)self.symbols.len();
    
    SymbolLocation location = { .storage_id = storage_id };
    if (kind == CONSTANT) location.const_id = CONST_INVALID;

    self.symbols.push({
        .name = name,
        .kind = kind,
        .declare_span = declare_span,
        .scope = self.current,
        .type_id = TYPE_INVALID,
        .location = location,
        .func_id = function_id,
        .sig_id = sig_id,
    });
    
    // io::printfn("symbol declare: %s, %d", name, id);
    
    scope.declarations.set(name, id); // overwrite on redeclaration

    return {
        .success = true,
        .status = prev != SYMBOL_INVALID && !new_local_binding ? REDECLARED : DECLARED,
        .id = id,
    };
}



//---------------------------------------------------------
fn SymbolId SymbolTable.lookup(&self, String name) {
    // io::printfn("symbol lookup: %s", name);
    ScopeId scope = self.current;
    // recursive lookup
    while (scope != SCOPE_NONE) {
        SymbolScope* current_scope = &self.scopes[scope];
        SymbolId? id = current_scope.declarations.get(name);
        if (try id) return id;
        scope = current_scope.parent;
    }
    return SYMBOL_INVALID;
}


//---------------------------------------------------------
fn Symbol*? SymbolTable.get_symbol_by_ref(&self, SymbolId id) {
    if (id < 0 || id >= self.symbols.len()) return SYMBOL_ERROR~;
    return &self.symbols[id];
}


//---------------------------------------------------------
// fn bool? SymbolTable.is_constant(SymbolTable* self, SymbolId id) {
//     Symbol* sym = self.get_symbol_by_ref(id)!;
//     return sym.kind == CONSTANT;
// }


//---------------------------------------------------------
fn Symbol*? SymbolTable.require_symbol(&self, SymbolId id, Token token, Diagnostics* diagnostics) {
    Symbol*? symbol = self.get_symbol_by_ref(id);
    if (catch err = symbol) {
        diagnostics.report_symbol_failed_to_get_symbol_ref(token);
        return SRC_ERROR~;
    }
    return symbol;
}


//---------------------------------------------------------
fn void SymbolTable.init_storage(&self, StmtId root) {
    // io::printfn("init storage: %d", root);
    self.storage.alloca_count.set(root, 0);
}


//---------------------------------------------------------
fn StorageId SymbolTable.make_storage(&self, StorageKind kind, StmtId root) {
    // increment alloca count for frame root
    // io::printfn("make storage: %d", root);
    int slot = self.storage.alloca_count.get(root)!!;
    self.storage.alloca_count.set(root, slot + 1);

    // make new storage location
    StorageId id = (int)self.storage.locations.len();
    self.storage.locations.push({
        .kind = kind,
        .frame_root = root,
        .slot = slot,
    });

    return id;    
}


// Keep frame registers nonnegative and distinguish globals in one operand.
fn int StorageLocation.encoded_address(StorageLocation location) =>
    location.kind == GLOBAL_SLOT ? ~location.slot : location.slot;
