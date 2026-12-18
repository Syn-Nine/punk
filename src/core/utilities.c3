//-----------------------------------------------------------------------------
// general support utilities
//-----------------------------------------------------------------------------
module punk;
import std::io;


//-----------------------------------------------------------------------------
// FUNCTIONS
//-----------------------------------------------------------------------------

// free memory and destroy the byte buffer object
//-----------------------------------------------------------------------------
fn void byte_buffer_release(ByteBuffer* buffer) {
    if (buffer.bytes.ptr != null) {
        mem::free(buffer.bytes.ptr);
    }
    *buffer = {};
}

//-----------------------------------------------------------------------------
// float is stored as binary32, whose first out-of-range positive value is 2^31.
fn int? checked_float_to_int(float value) {
    if (!(value >= -2147483648.0 && value < 2147483648.0)) return VM_ERROR~;
    return (int)value;
}
