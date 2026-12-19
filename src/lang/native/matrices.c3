module punk;


//---------------------------------------------------------
fn void Compiler.register_matrix_natives(Compiler* self) {
    TypeId integer = self.checker.basic_types.type_int;
    self.register_named_builtin("mat::eye", { { .type = integer, .name = "size" } },
        self.checker.basic_types.type_matrix, &native_matrix_eye);
}


//---------------------------------------------------------
fn VmValue native_matrix_eye(Vm* vm, VmValue[]* args) {
    int size = (*args)[0].data.ival;
    MatrixShape shape = { size, size, false };
    if (!shape.valid()) return math_error(vm, "matrix dimensions must be positive and contain at most 65536 cells.");
    VmValue value = new_matrix_value(shape);
    for (int i = 0; i < size; i++) {
        set_matrix_component(&value, i * size + i, { .kind = FLOAT, .data.fval = 1.0 });
    }
    return value;
}
