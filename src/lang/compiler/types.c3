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
    NUMERIC, SIZED, TYPE_VALUE,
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
}

struct TypeTable {
    List{Type} types;
    HashMap{String, TypeId} full_name_to_id;
    HashMap{TypeId, TypeId} list_types;
    List{String} list_type_names;
}



//-----------------------------------------------------------------------------
// FUNCTIONS
//-----------------------------------------------------------------------------

//-----------------------------------------------------------------------------
fn void TypeTable.destroy(TypeTable* self) {
    foreach (name : self.list_type_names) free(name.ptr);
    self.list_type_names.free();
    self.list_types.free();
    self.types.free();
    self.full_name_to_id.free();
}


//-----------------------------------------------------------------------------
fn TypeId TypeTable.insert(TypeTable* self, Type type) {
    TypeId? existing = self.full_name_to_id.get(type.full_name);
    if (try existing) return existing;

    TypeId id = (int)self.types.len();
    self.types.push(type);
    self.full_name_to_id.set(type.full_name, id);
    return id;
}




//-----------------------------------------------------------------------------
fn TypeId TypeTable.insert_leaf(TypeTable* self, TypeKind kind, String name) {
    return self.insert({
        .kind = kind, .name = name, .full_name = name,
        .child_kind = INVALID, .child_id = TYPE_INVALID,
    });
}


//-----------------------------------------------------------------------------
fn TypeId TypeTable.list_of(TypeTable* self, TypeId child) {
    int id = self.list_types.get(child) ?? TYPE_INVALID;
    if (id != TYPE_INVALID) return id;
    Type element = self.types[child];
    String name = string::format(mem, "list<%s>", element.full_name);
    id = self.insert({
        .kind = LIST, .name = "list", .full_name = name,
        .child_kind = element.kind, .child_id = child,
    });
    self.list_types.set(child, id);
    self.list_type_names.push(name);
    return id;
}
