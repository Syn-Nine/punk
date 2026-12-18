module punk;

fn void Compiler.register_type_predicates(Compiler* self) {
    TypeId[1] param = { self.checker.basic_types.type_var };
    TypeId result = self.checker.basic_types.type_bool;
    self.register_builtin("is_int", &param, result, &native_is_int);
    self.register_builtin("is_float", &param, result, &native_is_float);
    self.register_builtin("is_bool", &param, result, &native_is_bool);
    self.register_builtin("is_string", &param, result, &native_is_string);
    self.register_builtin("is_enum", &param, result, &native_is_enum);
    self.register_builtin("is_list", &param, result, &native_is_list);
    self.register_builtin("is_obj", &param, result, &native_is_obj);
    self.register_builtin("is_mat", &param, result, &native_unavailable_kind);
}

fn VmValue native_is_int(Vm* vm, VmValue[]* args) => { .kind = BOOL, .data.bval = (*args)[0].kind == INT };
fn VmValue native_is_float(Vm* vm, VmValue[]* args) => { .kind = BOOL, .data.bval = (*args)[0].kind == FLOAT };
fn VmValue native_is_bool(Vm* vm, VmValue[]* args) => { .kind = BOOL, .data.bval = (*args)[0].kind == BOOL };
fn VmValue native_is_string(Vm* vm, VmValue[]* args) => { .kind = BOOL, .data.bval = (*args)[0].kind == STRING };
fn VmValue native_is_enum(Vm* vm, VmValue[]* args) => { .kind = BOOL, .data.bval = (*args)[0].kind == ENUM };
fn VmValue native_is_list(Vm* vm, VmValue[]* args) => { .kind = BOOL, .data.bval = (*args)[0].kind == LIST };
fn VmValue native_is_obj(Vm* vm, VmValue[]* args) => { .kind = BOOL, .data.bval = (*args)[0].kind == OBJ };
fn VmValue native_unavailable_kind(Vm* vm, VmValue[]* args) => { .kind = BOOL, .data.bval = false };
