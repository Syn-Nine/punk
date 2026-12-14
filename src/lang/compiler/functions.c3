module punk;
import std::collections;

alias SignatureId = int;
const SignatureId SIGNATURE_INVALID = -1;


struct Signature {
    int param_start;
    int param_count;
    bool has_varargs;
    TypeId result_type;
}

struct SignatureTable {
    List{Signature} sigs;
    List{TypeId} params;
}



//-----------------------------------------------------------------------------
// FUNCTIONS
//-----------------------------------------------------------------------------

//-----------------------------------------------------------------------------
fn SignatureId SignatureTable.insert(
    SignatureTable* self,
    TypeId[] params,
    TypeId result_type,
    bool has_varargs)
{
    int start = (int)self.params.len();
    foreach (p : params) {
        self.params.push(p);
    }
    int count = (int)self.params.len() - start;
    
    SignatureId ret = (int)self.sigs.len();
    self.sigs.push({
        .param_start = start,
        .param_count = count,
        .has_varargs = has_varargs,
        .result_type = result_type,
    });

    return ret;
}