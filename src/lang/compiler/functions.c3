module punk;
import std::collections;

alias SignatureId = int;
const SignatureId SIGNATURE_INVALID = -1;


enum CallParameterCheck {
    NONE,
    OBJECT_KEY,
    ORDERABLE_LIST,
    NUMERIC_WEIGHTS,
    STRUCTURAL_WRITE,
}

struct CallParameter {
    TypeId type;
    String name;
    bool optional;
    bool reference;
    CallParameterCheck check;
}

fn CallParameter parameter(TypeId type, String name, bool optional = false, CallParameterCheck check = NONE) {
    return { .type = type, .name = name, .optional = optional, .check = check };
}

alias CallResultType = fn TypeId?(Checker*, CallArgument[]);

struct Signature {
    int param_start;
    int param_count;
    bool has_varargs;
    bool binds_arguments;
    TypeId result_type;
    CallResultType infer_result;
}

struct SignatureTable {
    List{Signature} sigs;
    List{CallParameter} params;
}



//---------------------------------------------------------
// FUNCTIONS
//---------------------------------------------------------

//---------------------------------------------------------
fn CallParameter[] SignatureTable.parameters(&self, Signature signature) {
    return self.params.array_view()[signature.param_start:signature.param_count];
}

fn SignatureId SignatureTable.insert(
    SignatureTable* self,
    CallParameter[] params,
    TypeId result_type,
    bool has_varargs,
    bool binds_arguments = false)
{
    int start = (int)self.params.len();
    self.params.push_all(params);
    
    SignatureId ret = (int)self.sigs.len();
    self.sigs.push({
        .param_start = start,
        .param_count = (int)params.len,
        .has_varargs = has_varargs,
        .binds_arguments = binds_arguments,
        .result_type = result_type,
    });

    return ret;
}