//-----------------------------------------------------------------------------
// compiler type lookup
//-----------------------------------------------------------------------------
module punk;
import std::io;
import std::collections;

alias TypeId = int;
const TypeId TYPE_INVALID = -1;

//-----------------------------------------------------------------------------
// ENUMERATIONS
//-----------------------------------------------------------------------------


enum TypeKind {
    BOOL, ENUM, FLOAT, INT, LIST, OBJ, STRING, VAR,
    INVALID,
}


//-----------------------------------------------------------------------------
// STRUCTURES
//-----------------------------------------------------------------------------


struct Type {
    String name;
    String full_name;
    TypeKind kind;
    TypeKind child_kind;
    TypeId child_id;
    SourceSpan span;
}

struct TypeTable {
    List{Type} types;
    HashMap{String, TypeId} full_name_to_id;
}



//-----------------------------------------------------------------------------
// FUNCTIONS
//-----------------------------------------------------------------------------

//-----------------------------------------------------------------------------
fn void TypeTable.destroy(TypeTable* self) {
    self.types.free();
    self.full_name_to_id.free();
}


//-----------------------------------------------------------------------------
fn TypeId TypeTable.insert(TypeTable* self, Type type) {
    // check if already in table
    if (self.full_name_to_id.has_key(type.full_name)) {
        return self.full_name_to_id.get(type.full_name)!!;
    }

    // io::printn(type);

    // not in table, add it
    TypeId id = (int)self.types.len();
    self.types.push(type);
    self.full_name_to_id.set(type.full_name, id);
    return id;
}