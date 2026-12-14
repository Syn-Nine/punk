//-----------------------------------------------------------------------------
// compiler symbols and lexical scopes
//-----------------------------------------------------------------------------
module punk;
import std::io;
import std::collections;

alias SymbolId = int;
alias ScopeId = int;

const SymbolId SYMBOL_INVALID = -1;
const ScopeId SCOPE_NONE = -1;
// const int AST_DECLARATION_NONE = -1;
// const int SYMBOL_TYPE_UNRESOLVED = -1;
// const int SYMBOL_STORAGE_UNASSIGNED = -1;

//-----------------------------------------------------------------------------
// ENUMERATIONS
//-----------------------------------------------------------------------------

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


//-----------------------------------------------------------------------------
// STRUCTURES
//-----------------------------------------------------------------------------


struct Symbol {
    String name;
    SymbolKind kind;
    SourceSpan declare_span;
    ScopeId scope;
    TypeId type_id;
    FuncId func_id;
    SignatureId sig_id;
    // int ast_declaration;
    // int storage_id;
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

struct SymbolTable {
    List{Symbol} symbols;
    List{SymbolScope} scopes;
    ScopeId current;
}


//-----------------------------------------------------------------------------
// FUNCTIONS
//-----------------------------------------------------------------------------

//-----------------------------------------------------------------------------
fn void SymbolTable.init(SymbolTable* self) {
    *self = {};
    self.scopes.push({ .parent = SCOPE_NONE });
    self.current = 0;
}


//-----------------------------------------------------------------------------
fn void SymbolTable.destroy(SymbolTable* self) {
    for (int i = 0; i < self.scopes.len(); i++) {
        self.scopes[i].declarations.free();
    }
    self.symbols.free();
    self.scopes.free();
    *self = {};
}


//-----------------------------------------------------------------------------
fn void SymbolTable.reset(SymbolTable* self) {
    self.destroy();
    self.init();
}


//-----------------------------------------------------------------------------
fn ScopeId SymbolTable.current_scope(SymbolTable* self) {
    return self.current;
}


// //-----------------------------------------------------------------------------
// fn ScopeId SymbolTable.parent_scope(SymbolTable* self, ScopeId scope) {
//     if (scope < 0 || scope >= self.scopes.len()) return SCOPE_NONE;
//     return self.scopes[scope].parent;
// }


//-----------------------------------------------------------------------------
fn ScopeId SymbolTable.enter_scope(SymbolTable* self) {
    ScopeId parent = self.current;
    ScopeId child = (ScopeId)self.scopes.len();
    self.scopes.push({ .parent = parent });
    self.current = child;
    return child;
}


//-----------------------------------------------------------------------------
fn void? SymbolTable.leave_scope(SymbolTable* self) {
    if (self.current == SCOPE_NONE) return SYMBOL_ERROR~;
    ScopeId parent = self.scopes[self.current].parent;
    if (parent == SCOPE_NONE) return SYMBOL_ERROR~;
    self.current = parent;
}


//-----------------------------------------------------------------------------
fn SymbolDeclareResult SymbolTable.declare(
    SymbolTable* self,
    String name,
    SymbolKind kind,
    SourceSpan declare_span,
    FuncId function_id = FUNC_INVALID,
    SignatureId sig_id = SIGNATURE_INVALID,
    )
{
    bool redeclared = false;
    
    // check for shadowing const or function
    SymbolId prev = self.lookup(name);
    if (SYMBOL_INVALID != prev) {        
        Symbol*? const_sym = self.get_symbol_by_ref(prev);
        if (catch err = const_sym) {
            return {
                .success = false,
                .status = INVALID_SYMBOL_ID,
                .id = prev,
            };
        }
        if (const_sym.kind == CONSTANT) {
            return {
                .success = false,
                .status = SHADOWS_CONSTANT,
                .id = prev,
            };
        }
        if (const_sym.kind == FUNCTION) {
            return {
                .success = false,
                .status = SHADOWS_FUNCTION,
                .id = prev,
            };
        }
        redeclared = true;
    }

    SymbolScope* scope = &self.scopes[self.current];
    
    SymbolId id = (SymbolId)self.symbols.len();
    
    self.symbols.push({
        .name = name,
        .kind = kind,
        .declare_span = declare_span,
        .scope = self.current,
        .type_id = TYPE_INVALID,
        .func_id = function_id,
        .sig_id = sig_id,
    });
    
    // io::printfn("symbol declare: %s, %d", name, id);
    
    scope.declarations.set(name, id); // overwrite on redeclaration

    return {
        .success = true,
        .status = redeclared ? REDECLARED : DECLARED,
        .id = id,
    };
}


//-----------------------------------------------------------------------------
// fn SymbolId SymbolTable.lookup_current(SymbolTable* self, String name) {
//     SymbolScope* scope = &self.scopes[self.current];
//     if (!scope.declarations.has_key(name)) return SYMBOL_INVALID;
//     return scope.declarations.get(name)!!;
// }


//-----------------------------------------------------------------------------
fn SymbolId SymbolTable.lookup(SymbolTable* self, String name) {
    // io::printfn("symbol lookup: %s", name);
    ScopeId scope = self.current;
    // recursive lookup
    while (scope != SCOPE_NONE) {
        SymbolScope* current_scope = &self.scopes[scope];
        if (current_scope.declarations.has_key(name)) {
            return current_scope.declarations.get(name)!!;
        }
        scope = current_scope.parent;
    }
    return SYMBOL_INVALID;
}


//-----------------------------------------------------------------------------
fn Symbol*? SymbolTable.get_symbol_by_ref(SymbolTable* self, SymbolId id) {
    if (id < 0 || id >= self.symbols.len()) return SYMBOL_ERROR~;
    return &self.symbols[id];
}


//-----------------------------------------------------------------------------
// fn bool? SymbolTable.is_constant(SymbolTable* self, SymbolId id) {
//     Symbol* sym = self.get_symbol_by_ref(id)!;
//     return sym.kind == CONSTANT;
// }