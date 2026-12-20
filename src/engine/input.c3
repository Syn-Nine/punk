//---------------------------------------------------------
// process input events received from the platform
//---------------------------------------------------------
module punk;
import std::io;
import std::collections;


//---------------------------------------------------------
// ENUMERATIONS
//---------------------------------------------------------

enum InputAction : int {
    UP,
    DOWN,
    LEFT,
    RIGHT,
    FIRE,
    START,
    MOUSE_LEFT,
    MOUSE_RIGHT,
    //
    SPACE,
    //
    INVALID
}

enum InputEdge {
    PRESS, RELEASE, HOLD,
}

struct InputHandler {
    int function;
    InputAction action;
    InputEdge edge;
}

fn InputAction input_action(String name) {
    foreach (action : InputAction::values) {
        if (name == InputAction::names[action]) return action;
    }
    return INVALID;
}

enum InputEventKind {
    ACTION,
    FOCUS_LOST,
    POINTER,
    PAD_AXIS,
    PAD_CONNECTION,
}

enum InputSource { KEYBOARD, GAMEPAD, MOUSE }


//---------------------------------------------------------
// CONSTANTS
//---------------------------------------------------------

const ACTION_COUNT = InputAction::len;
const MAX_INPUT_QUEUE_COUNT = 256;


//---------------------------------------------------------
// STRUCTURES
//---------------------------------------------------------

struct ActionState {
    bool pressed;
    bool held;
    bool released;
}

struct InputEvent {
    InputEventKind kind;
    InputAction action;
    bool down;
    InputSource source;
    Vec2 position;
}

struct InputQueue {
    InputEvent[MAX_INPUT_QUEUE_COUNT] events;
    int count;
    bool overflowed;
}

struct InputState {
    InputQueue queue;
    bool[ACTION_COUNT] pressed;
    bool[ACTION_COUNT] held;
    bool[ACTION_COUNT] released;
    char[ACTION_COUNT] sources;
    Vec2 pointer;
    Vec2 axes;
    bool pointer_inside;
    bool pad_connected;
}


//---------------------------------------------------------
// FUNCTIONS
//---------------------------------------------------------


// add an event to the input queue
//---------------------------------------------------------
fn void InputState.push(InputState* self, InputEvent evt) {
    if (self.queue.overflowed) return;
    if (self.queue.count >= MAX_INPUT_QUEUE_COUNT) {
        self.queue.overflowed = true;
        return;
    }

    self.queue.events[self.queue.count] = evt;
    self.queue.count++;
}


// clear action edges
//---------------------------------------------------------
fn void InputState.clear_edges(InputState* self) {
    self.pressed = {};
    self.released = {};
}


// clear action held and edges
//---------------------------------------------------------
fn void InputState.clear_held_and_edges(InputState* self) {
    self.held = {};
    self.sources = {};
    self.axes = {};
    self.pointer_inside = false;
    self.clear_edges();
}


// clear the input event queue
//---------------------------------------------------------
fn void InputState.queue_reset(InputState* self) {
    self.clear_held_and_edges();
    self.queue.count = 0;
    self.queue.overflowed = false;
}


// update held and edges for action
//---------------------------------------------------------
fn void InputState.action_event(InputState* self, InputEvent evt) {
    InputAction action = evt.action;
    if (action == INVALID) return;
    if (evt.source == MOUSE && evt.down && !self.pointer_inside) return;
    if (evt.source == GAMEPAD && !self.pad_connected) return;
    bool was_held = self.held[action];
    char bit = (char)(1 << (int)evt.source);
    if (evt.down) {
        self.sources[action] |= bit;
    } else {
        self.sources[action] &= (char)~bit;
    }
    bool is_held = self.sources[action] != 0;
    self.held[action] = is_held;
    if (!was_held && is_held) self.pressed[action] = true;
    if (was_held && !is_held) self.released[action] = true;
}


// update the state of input actions
//---------------------------------------------------------
fn void InputState.process(InputState* self) {
    self.clear_edges();

    if (self.queue.overflowed) {
        self.queue_reset();
        return;
    }

    for (int i = 0; i < self.queue.count; i++) {
        InputEvent evt = self.queue.events[i];
        switch (evt.kind) {
            case FOCUS_LOST:
                self.clear_held_and_edges();
            case ACTION:
                self.action_event(evt);
            case POINTER:
                self.pointer = evt.position;
                self.pointer_inside = evt.position.x >= 0 && evt.position.x < SCREEN_WIDTH &&
                    evt.position.y >= 0 && evt.position.y < SCREEN_HEIGHT;
            case PAD_AXIS:
                if (self.pad_connected) self.axes = evt.position;
            case PAD_CONNECTION:
                if (!evt.down && self.pad_connected) {
                    foreach (action : InputAction::values) {
                        self.action_event({ .kind = ACTION, .action = action, .source = GAMEPAD });
                    }
                    self.axes = {};
                }
                self.pad_connected = evt.down;
        }
    }

    self.queue.count = 0;
}


// check if an action is held
//---------------------------------------------------------
fn bool InputState.is_held(InputState* self, InputAction action) {
    return self.held[action];
}


// check if an action was pressed
//---------------------------------------------------------
fn bool InputState.was_pressed(InputState* self, InputAction action) {
    return self.pressed[action];
}


// check if an action was released
//---------------------------------------------------------
fn bool InputState.was_released(InputState* self, InputAction action) {
    return self.released[action];
}
