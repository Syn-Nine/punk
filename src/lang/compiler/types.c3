//---------------------------------------------------------
// compiler type lookup
//---------------------------------------------------------
module punk;
import std::io;
import std::collections;

alias TypeId = int;
const TypeId TYPE_INVALID = -1;

// Stable IDs for the core types. Register them in this order before interning source types.
const TypeId TYPE_BOOL = 0;
const TypeId TYPE_ENUM = 1;
const TypeId TYPE_FLOAT = 2;
const TypeId TYPE_INT = 3;
const TypeId TYPE_STRING = 4;
const TypeId TYPE_VAR = 5;
const TypeId TYPE_NUMERIC = 6;
const TypeId TYPE_LIST_DYNAMIC = 7;
const TypeId TYPE_LIST_INPUT = 8;
const TypeId TYPE_OBJ = 9;
const TypeId TYPE_MATRIX = 10;
const TypeId TYPE_SIZED = 11;
const TypeId TYPE_INSPECTION = 12;
const TypeId TYPE_DRAW_PAIR = 13;

//---------------------------------------------------------
// ENUMERATIONS
//---------------------------------------------------------


enum TypeKind {
    BOOL, ENUM, FLOAT, INT, LIST, OBJ, STRING, VAR, VECTOR, MATRIX,
    NUMERIC, SIZED, LIST_INPUT, TYPE_VALUE, DRAW_PAIR,
    INVALID,
    REFERENCE, // IR-only register type for an addressable binding.
}


//---------------------------------------------------------
// STRUCTURES
//---------------------------------------------------------


struct Type {
    String name;
    String full_name;
    TypeKind kind;
    TypeKind child_kind;
    TypeId child_id;
    VectorShape vector;
    MatrixShape matrix;
}

struct TypeTable {
    List{Type} types;
    HashMap{String, TypeId} full_name_to_id;
    HashMap{TypeId, TypeId} list_types;
    List{String} owned_type_names;
}



//---------------------------------------------------------
// FUNCTIONS
//---------------------------------------------------------

//---------------------------------------------------------
fn void TypeTable.destroy(&self) {
    foreach (name : self.owned_type_names) free(name.ptr);
    self.owned_type_names.free();
    self.list_types.free();
    self.types.free();
    self.full_name_to_id.free();
}


//---------------------------------------------------------
fn TypeId TypeTable.insert(&self, Type type) {
    TypeId? existing = self.full_name_to_id.get(type.full_name);
    if (try existing) return existing;

    TypeId id = (int)self.types.len();
    self.types.push(type);
    self.full_name_to_id.set(type.full_name, id);
    return id;
}




//---------------------------------------------------------
fn TypeId TypeTable.insert_leaf(&self, TypeKind kind, String name) {
    return self.insert({
        .kind = kind, .name = name, .full_name = name,
        .child_kind = INVALID, .child_id = TYPE_INVALID,
    });
}


//---------------------------------------------------------
fn TypeId TypeTable.list_of(&self, TypeId child) {
    int id = self.list_types.get(child) ?? TYPE_INVALID;
    if (id != TYPE_INVALID) return id;
    Type element = self.types[child];
    String name = string::format(mem, "list<%s>", element.full_name);
    id = self.insert({
        .kind = LIST, .name = "list", .full_name = name,
        .child_kind = element.kind, .child_id = child,
    });
    self.list_types.set(child, id);
    self.owned_type_names.push(name);
    return id;
}


struct BuiltinType {
    TypeId id;
    TypeKind kind;
    String name;
}

fn void TypeTable.init_builtin_types(&self) {
    assert(self.types.is_empty());
    BuiltinType[*] types = {
        { TYPE_BOOL, BOOL, "bool" },
        { TYPE_ENUM, ENUM, "enum" },
        { TYPE_FLOAT, FLOAT, "float" },
        { TYPE_INT, INT, "int" },
        { TYPE_STRING, STRING, "string" },
        { TYPE_VAR, VAR, "var" },
        { TYPE_NUMERIC, NUMERIC, "numeric" },
        { TYPE_LIST_DYNAMIC, LIST, "" },
        { TYPE_LIST_INPUT, LIST_INPUT, "list" },
        { TYPE_OBJ, OBJ, "obj" },
        { TYPE_MATRIX, MATRIX, "mat" },
        { TYPE_SIZED, SIZED, "string or list" },
        { TYPE_INSPECTION, TYPE_VALUE, "TypeKind" },
        { TYPE_DRAW_PAIR, DRAW_PAIR, "list or two-component vector" },
    };
    foreach (type : types) {
        TypeId id = type.id == TYPE_LIST_DYNAMIC ? self.list_of(TYPE_VAR) : self.insert_leaf(type.kind, type.name);
        assert(id == type.id);
    }
}
